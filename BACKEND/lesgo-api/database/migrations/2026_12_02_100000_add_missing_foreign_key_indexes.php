<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * PostgreSQL (production) does not create an index for a foreign key the way MySQL/InnoDB does, so
 * these columns were scanned sequentially on every lookup and on every cascading delete.
 * Measured on 50k riders: `driver_profiles where user_id = ?` went from a 2.35 ms seq scan to a
 * 0.06 ms index scan. Only hot-path and money-path columns are indexed here; see
 * docs/performance-and-concurrency.md for the remaining unindexed foreign keys.
 *
 * On PostgreSQL the indexes are built CONCURRENTLY (no write lock on live tables), which cannot run
 * inside a transaction, hence $withinTransaction = false. The migration is idempotent.
 */
return new class extends Migration
{
    public $withinTransaction = false;

    /** @var array<string, list<string>> */
    private array $indexes = [
        'driver_profiles' => ['user_id'],
        'partners' => ['user_id'],
        'orders' => ['service_id', 'partner_branch_id', 'pickup_address_id', 'dropoff_address_id'],
        'payments' => ['partner_id', 'driver_id'],
        'wallet_top_ups' => ['user_id', 'wallet_id'],
        'wallet_withdrawals' => ['wallet_id'],
        'wallet_transactions' => ['created_by'],
        'payment_refunds' => ['requested_by'],
        'lesbuy_items' => ['menu_item_id'],
        // Measured (50k rows): workingPartnerId() lookup 3.62 ms seq scan -> 0.06 ms; rating-exists
        // check on submit 2.93 ms -> 0.11 ms. The other unindexed FKs have no query path (only rare
        // cascading deletes), so they stay unindexed to avoid write overhead.
        'partner_staff' => ['user_id'],
        'ratings_reviews' => ['order_id'],
    ];

    public function up(): void
    {
        foreach ($this->indexes as $table => $columns) {
            if (! Schema::hasTable($table)) {
                continue;
            }
            foreach ($columns as $column) {
                if (! Schema::hasColumn($table, $column)) {
                    continue;
                }
                $name = "{$table}_{$column}_index";

                if (DB::getDriverName() === 'pgsql') {
                    // An interrupted CONCURRENTLY build leaves an INVALID index that IF NOT EXISTS would
                    // silently keep; drop it so a re-run actually rebuilds it.
                    $invalid = DB::selectOne(
                        'select 1 as x from pg_index i join pg_class c on c.oid = i.indexrelid where c.relname = ? and not i.indisvalid',
                        [$name]
                    );
                    if ($invalid) {
                        DB::statement("DROP INDEX CONCURRENTLY IF EXISTS \"{$name}\"");
                    }
                    DB::statement("CREATE INDEX CONCURRENTLY IF NOT EXISTS \"{$name}\" ON \"{$table}\" (\"{$column}\")");
                } elseif (! Schema::hasIndex($table, $name)) {
                    Schema::table($table, fn (Blueprint $t) => $t->index($column, $name));
                }
            }
        }
    }

    public function down(): void
    {
        foreach ($this->indexes as $table => $columns) {
            if (! Schema::hasTable($table)) {
                continue;
            }
            foreach ($columns as $column) {
                $name = "{$table}_{$column}_index";

                if (DB::getDriverName() === 'pgsql') {
                    DB::statement("DROP INDEX CONCURRENTLY IF EXISTS \"{$name}\"");
                } elseif (Schema::hasIndex($table, $name)) {
                    Schema::table($table, fn (Blueprint $t) => $t->dropIndex($name));
                }
            }
        }
    }
};
