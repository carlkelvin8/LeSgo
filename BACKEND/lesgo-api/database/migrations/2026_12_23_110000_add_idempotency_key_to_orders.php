<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Lets the database refuse a second booking for the same Idempotency-Key, so a booking that is
 * sent again (lost reply, double tap) can never create a second order or a second charge.
 *
 * Production safety (PostgreSQL): both columns are nullable without a default, so adding them does
 * not rewrite the table, and lock_timeout makes the change fail fast instead of blocking orders.
 * The index is built CONCURRENTLY, which cannot run in a transaction. Existing rows have no key,
 * and NULLs never collide. Safe to run again after a partial failure.
 */
return new class extends Migration
{
    public $withinTransaction = false;

    private const INDEX = 'orders_customer_idempotency_key_unique';

    public function up(): void
    {
        if (DB::getDriverName() === 'pgsql') {
            DB::transaction(function () {
                // LOCAL, so a pooled connection never keeps the setting.
                DB::statement("SET LOCAL lock_timeout = '5s'");
                DB::statement('ALTER TABLE "orders" ADD COLUMN IF NOT EXISTS "idempotency_key" varchar(100) NULL, ADD COLUMN IF NOT EXISTS "idempotency_hash" varchar(64) NULL');
            });

            // An interrupted CONCURRENTLY build leaves an invalid index behind.
            $invalid = DB::selectOne(
                'select 1 as x from pg_index i join pg_class c on c.oid = i.indexrelid where c.relname = ? and not i.indisvalid',
                [self::INDEX]
            );
            if ($invalid) {
                DB::statement('DROP INDEX CONCURRENTLY IF EXISTS "'.self::INDEX.'"');
            }

            DB::statement('CREATE UNIQUE INDEX CONCURRENTLY IF NOT EXISTS "'.self::INDEX.'" ON "orders" ("customer_id", "idempotency_key")');

            return;
        }

        if (! Schema::hasColumn('orders', 'idempotency_key')) {
            Schema::table('orders', function (Blueprint $table) {
                $table->string('idempotency_key', 100)->nullable();
                $table->string('idempotency_hash', 64)->nullable();
                $table->unique(['customer_id', 'idempotency_key'], self::INDEX);
            });
        }
    }

    public function down(): void
    {
        if (DB::getDriverName() === 'pgsql') {
            DB::statement('DROP INDEX CONCURRENTLY IF EXISTS "'.self::INDEX.'"');
            DB::transaction(function () {
                // LOCAL, so a pooled connection never keeps the setting.
                DB::statement("SET LOCAL lock_timeout = '5s'");
                DB::statement('ALTER TABLE "orders" DROP COLUMN IF EXISTS "idempotency_key", DROP COLUMN IF EXISTS "idempotency_hash"');
            });

            return;
        }

        Schema::table('orders', function (Blueprint $table) {
            $table->dropUnique(self::INDEX);
            $table->dropColumn(['idempotency_key', 'idempotency_hash']);
        });
    }
};
