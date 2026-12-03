<?php

namespace Tests\Feature;

use App\Models\User;
use App\Models\Wallet;
use App\Services\WalletService;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Artisan;
use Illuminate\Support\Facades\DB;
use Tests\TestCase;

/** `lesgo:migration-preflight` is run against production before deploy: it must never write. */
class MigrationPreflightTest extends TestCase
{
    use RefreshDatabase;

    public function test_preflight_is_read_only_and_passes_on_a_clean_migrated_database(): void
    {
        $user = User::factory()->create(['role' => 'driver']);
        Wallet::factory()->create(['user_id' => $user->id, 'balance' => 0]);
        WalletService::credit($user, 25.0, 'seed credit');

        DB::connection()->enableQueryLog();
        $exit = Artisan::call('lesgo:migration-preflight');
        $output = Artisan::output();

        $writes = collect(DB::connection()->getQueryLog())->pluck('query')
            ->filter(fn ($sql) => preg_match('/^\s*(insert|update|delete|alter|drop|truncate|create)\b/i', $sql));

        $this->assertCount(0, $writes, 'preflight must not write: '.$writes->implode(' | '));
        $this->assertSame(0, $exit, $output);
        $this->assertStringContainsString('Nothing was changed', $output);
    }

    public function test_preflight_blocks_on_duplicate_idempotency_keys(): void
    {
        if (DB::getDriverName() === 'pgsql') {
            $this->markTestSkipped('The unique index makes duplicates impossible to create on PostgreSQL.');
        }

        // On SQLite, recreate the column without its unique index to simulate a bad production state.
        DB::statement('DROP INDEX IF EXISTS wallet_transactions_idempotency_key_unique');
        $user = User::factory()->create(['role' => 'driver']);
        $wallet = Wallet::factory()->create(['user_id' => $user->id, 'balance' => 0]);
        foreach ([1, 2] as $i) {
            DB::table('wallet_transactions')->insert([
                'wallet_id' => $wallet->id, 'type' => 'credit', 'amount' => 1, 'balance_before' => 0, 'balance_after' => 1,
                'description' => 'dup '.$i, 'idempotency_key' => 'same-key', 'created_at' => now(), 'updated_at' => now(),
            ]);
        }

        $this->assertSame(1, Artisan::call('lesgo:migration-preflight'));
        $this->assertStringContainsString('BLOCK', Artisan::output());
    }
}
