<?php

namespace App\Console\Commands;

use Illuminate\Console\Command;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * READ-ONLY checks to run against the target database before deploying this release's migrations.
 * It never writes (SELECT / catalog queries only) and never prints row contents, only counts.
 *
 * Exit code 1 = a blocking problem (fix before deploying); warnings are informational.
 */
class MigrationPreflight extends Command
{
    protected $signature = 'lesgo:migration-preflight';

    protected $description = 'Read-only database checks before deploying the hardening migrations';

    /** @var list<array{string,string,string}> */
    private array $rows = [];

    private bool $blocking = false;

    public function handle(): int
    {
        $pgsql = DB::getDriverName() === 'pgsql';

        $this->check('PHP >= 8.4.1 (locked dependencies require it)', PHP_VERSION_ID >= 80401, 'PHP '.PHP_VERSION, true);

        if ($pgsql) {
            $version = (int) DB::selectOne('show server_version_num')->server_version_num;
            $this->check('PostgreSQL 15.x (production engine)', intdiv($version, 10000) === 15, 'server_version_num '.$version, false);

            $long = DB::selectOne("select count(*) as n from pg_stat_activity where state <> 'idle' and xact_start < now() - interval '5 minutes' and pid <> pg_backend_pid()")->n;
            $this->check('No transactions open > 5 min (they stall CREATE INDEX CONCURRENTLY)', (int) $long === 0, $long.' long transaction(s)', false);

            $invalid = DB::selectOne('select count(*) as n from pg_index i join pg_class c on c.oid = i.indexrelid where not i.indisvalid')->n;
            $this->check('No INVALID indexes left by an interrupted build', (int) $invalid === 0, $invalid.' invalid', false);

            if (Schema::hasTable('payment_refunds')) {
                $type = DB::selectOne("select data_type from information_schema.columns where table_name = 'payment_refunds' and column_name = 'idempotency_key'")?->data_type;
                $this->check('payment_refunds.idempotency_key is uuid (refund keys are UUIDv5)', $type === 'uuid', 'type '.($type ?? 'missing'), false);
            }
        }

        $pending = $this->pendingMigrations();
        $expected = ['2026_12_01_100000_create_payment_webhook_events_table', '2026_12_01_110000_add_idempotency_key_to_wallet_transactions', '2026_12_02_100000_add_missing_foreign_key_indexes'];
        $unexpected = array_values(array_diff($pending, $expected));
        $this->check('Only this release\'s migrations are pending', $unexpected === [], count($pending).' pending'.($unexpected ? '; unexpected: '.implode(', ', $unexpected) : ''), false);

        if (in_array('2026_12_01_100000_create_payment_webhook_events_table', $pending, true)) {
            $this->check('payment_webhook_events does not already exist', ! Schema::hasTable('payment_webhook_events'), Schema::hasTable('payment_webhook_events') ? 'exists (migration skips create)' : 'absent', false);
        }

        if (Schema::hasTable('wallet_transactions')) {
            $hasKey = Schema::hasColumn('wallet_transactions', 'idempotency_key');
            if ($hasKey) {
                $dupKeys = DB::selectOne('select count(*) as n from (select idempotency_key from wallet_transactions where idempotency_key is not null group by idempotency_key having count(*) > 1) d')->n;
                $this->check('No duplicate wallet_transactions.idempotency_key values', (int) $dupKeys === 0, $dupKeys.' duplicated key(s)', true);
            }

            $dupCredits = DB::selectOne("select count(*) as n from (select wallet_id, source_type, source_id, description from wallet_transactions where type = 'credit' and source_type is not null and source_id is not null group by wallet_id, source_type, source_id, description having count(*) > 1) d")->n;
            $this->check('Historical duplicate credits (same wallet/source/description)', (int) $dupCredits === 0, $dupCredits.' group(s) — review; the new key prevents new ones', false);

            $size = (int) DB::table('wallet_transactions')->count();
            $this->rows[] = ['INFO', 'wallet_transactions rows (index build size)', (string) $size];
        }

        if ($pgsql && Schema::hasTable('wallets') && Schema::hasTable('wallet_transactions')) {
            $mismatch = DB::selectOne(<<<'SQL'
                select count(*) as n from wallets w
                join lateral (
                    select balance_after from wallet_transactions t
                    where t.wallet_id = w.id order by t.id desc limit 1
                ) last on true
                where round(w.balance::numeric, 2) <> round(last.balance_after::numeric, 2)
            SQL)->n ?? 0;
            $this->check('Wallet balance equals its last ledger balance_after', (int) $mismatch === 0, $mismatch.' wallet(s) differ — reconcile before release', false);
        }

        if (Schema::hasTable('payments')) {
            $dupPaid = DB::selectOne("select count(*) as n from (select order_id from payments where status = 'paid' and order_id is not null group by order_id having count(*) > 1) d")->n;
            $this->check('No order has more than one paid payment', (int) $dupPaid === 0, $dupPaid.' order(s)', false);
        }

        if (Schema::hasTable('audit_logs') && Schema::hasColumn('audit_logs', 'occurred_at')) {
            $default = $pgsql ? DB::selectOne("select column_default from information_schema.columns where table_name = 'audit_logs' and column_name = 'occurred_at'")?->column_default : null;
            $this->rows[] = ['INFO', 'audit_logs.occurred_at DB default', $default ?? 'none (the AuditLog model now sets it)'];
        }

        $this->table(['Result', 'Check', 'Detail'], $this->rows);
        $this->line($this->blocking ? 'BLOCKING problems found: do not deploy.' : 'No blocking problems. Review WARN rows. Nothing was changed.');

        return $this->blocking ? self::FAILURE : self::SUCCESS;
    }

    private function check(string $label, bool $ok, string $detail, bool $blocking): void
    {
        $this->rows[] = [$ok ? 'OK' : ($blocking ? 'BLOCK' : 'WARN'), $label, $detail];
        if (! $ok && $blocking) {
            $this->blocking = true;
        }
    }

    /** @return list<string> */
    private function pendingMigrations(): array
    {
        $files = collect(glob(database_path('migrations/*.php')))->map(fn ($f) => basename($f, '.php'));
        $ran = Schema::hasTable('migrations') ? DB::table('migrations')->pluck('migration') : collect();

        return $files->diff($ran)->values()->all();
    }
}
