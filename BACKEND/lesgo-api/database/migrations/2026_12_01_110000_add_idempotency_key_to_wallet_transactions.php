<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Adds a nullable, unique `wallet_transactions.idempotency_key` so the same logical credit can never
 * be applied twice, even when two workers pass the application-level "already credited?" check.
 *
 * Production safety (PostgreSQL, wallet_transactions is hot and large):
 *  - The column is nullable with no default, so ADD COLUMN is a catalog-only change (no table
 *    rewrite). It still needs a brief ACCESS EXCLUSIVE lock, so `lock_timeout` makes it fail fast
 *    (and the deploy can be retried) instead of queueing behind a long query and blocking every
 *    wallet write behind it.
 *  - The unique index is built CONCURRENTLY, so credits/debits are never blocked while it builds.
 *    That cannot run inside a transaction, hence $withinTransaction = false.
 *  - Existing rows are all NULL and PostgreSQL unique indexes allow many NULLs, so existing
 *    production data cannot violate the constraint.
 * The migration is idempotent and safe to re-run after a partial failure.
 */
return new class extends Migration
{
    public $withinTransaction = false;

    private const INDEX = 'wallet_transactions_idempotency_key_unique';

    public function up(): void
    {
        if (! Schema::hasTable('wallet_transactions')) {
            return;
        }

        if (DB::getDriverName() === 'pgsql') {
            DB::statement("SET lock_timeout = '5s'");
            try {
                DB::statement('ALTER TABLE "wallet_transactions" ADD COLUMN IF NOT EXISTS "idempotency_key" varchar(120) NULL');
            } finally {
                DB::statement('RESET lock_timeout');
            }

            // A previous CONCURRENTLY build that was interrupted leaves an INVALID index behind;
            // drop it so the rebuild below can succeed.
            $invalid = DB::selectOne(
                'select 1 as x from pg_index i join pg_class c on c.oid = i.indexrelid where c.relname = ? and not i.indisvalid',
                [self::INDEX]
            );
            if ($invalid) {
                DB::statement('DROP INDEX CONCURRENTLY IF EXISTS "'.self::INDEX.'"');
            }

            DB::statement('CREATE UNIQUE INDEX CONCURRENTLY IF NOT EXISTS "'.self::INDEX.'" ON "wallet_transactions" ("idempotency_key")');

            return;
        }

        if (! Schema::hasColumn('wallet_transactions', 'idempotency_key')) {
            Schema::table('wallet_transactions', function (Blueprint $table) {
                $table->string('idempotency_key', 120)->nullable()->unique(self::INDEX);
            });
        }
    }

    public function down(): void
    {
        if (! Schema::hasTable('wallet_transactions') || ! Schema::hasColumn('wallet_transactions', 'idempotency_key')) {
            return;
        }

        if (DB::getDriverName() === 'pgsql') {
            DB::statement('DROP INDEX CONCURRENTLY IF EXISTS "'.self::INDEX.'"');
            DB::statement("SET lock_timeout = '5s'");
            try {
                DB::statement('ALTER TABLE "wallet_transactions" DROP COLUMN IF EXISTS "idempotency_key"');
            } finally {
                DB::statement('RESET lock_timeout');
            }

            return;
        }

        Schema::table('wallet_transactions', function (Blueprint $table) {
            $table->dropUnique(self::INDEX);
            $table->dropColumn('idempotency_key');
        });
    }
};
