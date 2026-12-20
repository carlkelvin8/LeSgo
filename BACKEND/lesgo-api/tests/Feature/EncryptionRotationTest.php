<?php

namespace Tests\Feature;

use App\Models\TwoFactorAuth;
use App\Models\User;
use App\Models\WalletLinkedAccount;
use App\Services\TwoFactorAuthService;
use App\Support\EncryptionRotation;
use App\Support\EncryptionRotationAborted;
use Illuminate\Contracts\Encryption\DecryptException;
use Illuminate\Encryption\Encrypter;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Artisan;
use Illuminate\Support\Facades\Crypt;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Log;
use PragmaRX\Google2FA\Google2FA;
use Tests\TestCase;

/**
 * Key rotation for the two encrypted columns of this app:
 *   wallet_linked_accounts.account_details_encrypted (encrypted:array cast, payout destinations)
 *   two_factor_auth.secret                           (encrypt()/decrypt(), TOTP secrets)
 * Every record here is synthetic. The keys are generated per test and never leave the process.
 */
class EncryptionRotationTest extends TestCase
{
    use RefreshDatabase;

    private const CIPHER = 'AES-256-CBC';

    private string $oldKey;

    private string $newKey;

    protected function setUp(): void
    {
        parent::setUp();
        config(['app.cipher' => self::CIPHER]);
        $this->oldKey = $this->makeKey();
        $this->newKey = $this->makeKey();
    }

    // ---- helpers ----------------------------------------------------------------------------

    private function makeKey(): string
    {
        return 'base64:'.base64_encode(Encrypter::generateKey(self::CIPHER));
    }

    private function useKeys(string $current, array $previous = []): void
    {
        config(['app.key' => $current, 'app.previous_keys' => $previous]);
        app()->forgetInstance('encrypter');
        Crypt::clearResolvedInstance('encrypter');
    }

    private function encrypterFor(string $key): Encrypter
    {
        return new Encrypter(base64_decode(substr($key, 7)), self::CIPHER);
    }

    /** @return array{User, string, array} user, totp secret, payout details */
    private function enrolledUser(): array
    {
        $user = User::factory()->create(['role' => 'customer']);
        $secret = (new Google2FA)->generateSecretKey();
        TwoFactorAuth::create([
            'user_id' => $user->id,
            'method' => 'totp',
            'secret' => encrypt($secret),
            'is_enabled' => true,
            'enabled_at' => now(),
        ]);
        $details = ['account_number' => '09171234567', 'account_name' => 'SYNTHETIC PAYOUT NAME'];
        WalletLinkedAccount::create([
            'user_id' => $user->id,
            'provider' => 'gcash',
            'account_last4' => '4567',
            'account_details_encrypted' => $details,
        ]);

        return [$user, $secret, $details];
    }

    private function rotation(): EncryptionRotation
    {
        return EncryptionRotation::fromConfig();
    }

    private function raw(string $table, string $column): array
    {
        return DB::table($table)->orderBy('id')->pluck($column)->all();
    }

    // ---- behaviour --------------------------------------------------------------------------

    public function test_dry_run_reports_counts_and_changes_nothing(): void
    {
        $this->useKeys($this->oldKey);
        $this->enrolledUser();
        $this->enrolledUser();
        $beforeWallet = $this->raw('wallet_linked_accounts', 'account_details_encrypted');
        $beforeTotp = $this->raw('two_factor_auth', 'secret');

        $this->useKeys($this->newKey, [$this->oldKey]);
        $report = $this->rotation()->inspect();

        $this->assertSame(2, $report->table('wallet_linked_accounts')['rotatable']);
        $this->assertSame(2, $report->table('two_factor_auth')['rotatable']);
        $this->assertSame(0, $report->totalCurrent());
        $this->assertSame($beforeWallet, $this->raw('wallet_linked_accounts', 'account_details_encrypted'));
        $this->assertSame($beforeTotp, $this->raw('two_factor_auth', 'secret'));
    }

    public function test_rotation_makes_everything_readable_with_only_the_new_key_and_keeps_wallet_and_2fa_working(): void
    {
        $this->useKeys($this->oldKey);
        [$user, $secret, $details] = $this->enrolledUser();

        $this->useKeys($this->newKey, [$this->oldKey]);
        $report = $this->rotation()->rotate();
        $this->assertSame(2, $report->totalRotated());

        // The previous (compromised) key is gone: nothing may depend on it any more.
        $this->useKeys($this->newKey);
        $this->assertSame($details, WalletLinkedAccount::where('user_id', $user->id)->firstOrFail()->account_details_encrypted);
        $code = (new Google2FA)->getCurrentOtp($secret);
        $this->assertTrue(app(TwoFactorAuthService::class)->verifyTotp($user, $code));

        // And the old key alone can no longer read the new ciphertext.
        $stored = DB::table('two_factor_auth')->value('secret');
        $this->expectException(DecryptException::class);
        $this->encrypterFor($this->oldKey)->decrypt($stored);
    }

    public function test_the_stored_payload_format_is_preserved_for_both_serialisation_styles(): void
    {
        $this->useKeys($this->oldKey);
        $user = User::factory()->create();
        $serialized = $this->encrypterFor($this->oldKey)->encrypt('SYNTHETIC-SECRET-A');          // encrypt()
        $plain = $this->encrypterFor($this->oldKey)->encryptString('SYNTHETIC-SECRET-B');         // Crypt::encryptString()
        DB::table('two_factor_auth')->insert([
            ['user_id' => $user->id, 'method' => 'totp', 'secret' => $serialized, 'is_enabled' => false, 'created_at' => now(), 'updated_at' => now()],
            ['user_id' => User::factory()->create()->id, 'method' => 'totp', 'secret' => $plain, 'is_enabled' => false, 'created_at' => now(), 'updated_at' => now()],
        ]);

        $this->useKeys($this->newKey, [$this->oldKey]);
        $this->rotation()->rotate();

        $new = $this->encrypterFor($this->newKey);
        [$a, $b] = $this->raw('two_factor_auth', 'secret');
        $this->assertSame('SYNTHETIC-SECRET-A', $new->decrypt($a));          // still serialised
        $this->assertSame('SYNTHETIC-SECRET-B', $new->decryptString($b));    // still raw
    }

    public function test_second_run_is_a_no_op(): void
    {
        $this->useKeys($this->oldKey);
        $this->enrolledUser();
        $this->useKeys($this->newKey, [$this->oldKey]);
        $this->rotation()->rotate();
        $afterFirst = $this->raw('two_factor_auth', 'secret');

        $second = $this->rotation()->rotate();

        $this->assertSame(0, $second->totalRotated());
        $this->assertSame(2, $second->totalCurrent());
        $this->assertSame($afterFirst, $this->raw('two_factor_auth', 'secret'));
    }

    public function test_an_undecryptable_row_aborts_and_rolls_back_every_table(): void
    {
        $this->useKeys($this->oldKey);
        $this->enrolledUser();
        DB::table('two_factor_auth')->insert([
            'user_id' => User::factory()->create()->id, 'method' => 'totp',
            'secret' => $this->encrypterFor($this->makeKey())->encrypt('SYNTHETIC-FOREIGN'),
            'is_enabled' => false, 'created_at' => now(), 'updated_at' => now(),
        ]);
        $walletBefore = $this->raw('wallet_linked_accounts', 'account_details_encrypted');
        $totpBefore = $this->raw('two_factor_auth', 'secret');

        $this->useKeys($this->newKey, [$this->oldKey]);
        try {
            $this->rotation()->rotate();
            $this->fail('rotation must refuse to run with an undecryptable row');
        } catch (EncryptionRotationAborted $e) {
            $this->assertStringNotContainsString('SYNTHETIC', $e->getMessage());
        }

        $this->assertSame($walletBefore, $this->raw('wallet_linked_accounts', 'account_details_encrypted'));
        $this->assertSame($totpBefore, $this->raw('two_factor_auth', 'secret'));
    }

    public function test_skip_undecryptable_rotates_the_rest_and_leaves_the_unreadable_row_untouched(): void
    {
        $this->useKeys($this->oldKey);
        $this->enrolledUser();
        $foreign = $this->encrypterFor($this->makeKey())->encrypt('SYNTHETIC-FOREIGN');
        DB::table('two_factor_auth')->insert([
            'user_id' => User::factory()->create()->id, 'method' => 'totp', 'secret' => $foreign,
            'is_enabled' => false, 'created_at' => now(), 'updated_at' => now(),
        ]);

        $this->useKeys($this->newKey, [$this->oldKey]);
        $report = $this->rotation()->allowUndecryptable()->rotate();

        $this->assertSame(1, $report->table('two_factor_auth')['undecryptable']);
        $this->assertSame(2, $report->totalRotated());
        $this->assertContains($foreign, $this->raw('two_factor_auth', 'secret'));
    }

    public function test_null_columns_are_ignored(): void
    {
        $this->useKeys($this->oldKey);
        DB::table('two_factor_auth')->insert([
            'user_id' => User::factory()->create()->id, 'method' => 'sms', 'secret' => null,
            'is_enabled' => false, 'created_at' => now(), 'updated_at' => now(),
        ]);
        $this->useKeys($this->newKey, [$this->oldKey]);

        $report = $this->rotation()->rotate();

        $this->assertSame(0, $report->table('two_factor_auth')['total']);
    }

    public function test_rotation_is_reversible_by_swapping_the_keys(): void
    {
        $this->useKeys($this->oldKey);
        [$user, $secret, $details] = $this->enrolledUser();
        $this->useKeys($this->newKey, [$this->oldKey]);
        $this->rotation()->rotate();

        $this->useKeys($this->oldKey, [$this->newKey]);   // roll back after the commit
        $this->rotation()->rotate();

        $this->useKeys($this->oldKey);
        $this->assertSame($details, WalletLinkedAccount::where('user_id', $user->id)->firstOrFail()->account_details_encrypted);
        $this->assertSame($secret, decrypt(DB::table('two_factor_auth')->value('secret')));
    }

    public function test_a_database_error_mid_run_rolls_everything_back_and_reveals_nothing(): void
    {
        $this->useKeys($this->oldKey);
        $this->enrolledUser();
        $this->enrolledUser();
        $before = $this->raw('wallet_linked_accounts', 'account_details_encrypted');
        $this->useKeys($this->newKey, [$this->oldKey]);

        $seen = 0;
        DB::beforeExecuting(function (string $query, array $bindings) use (&$seen) {
            if (str_starts_with($query, 'update "two_factor_auth"') && ++$seen === 2) {
                throw new \RuntimeException('simulated failure '.json_encode($bindings));
            }
        });

        $this->artisan('lesgo:rotate-encryption', ['--apply' => true, '--force' => true])->assertFailed();
        $this->assertSame($before, $this->raw('wallet_linked_accounts', 'account_details_encrypted'));
    }

    // ---- command, output and logs -----------------------------------------------------------

    public function test_command_defaults_to_a_dry_run(): void
    {
        $this->useKeys($this->oldKey);
        $this->enrolledUser();
        $before = $this->raw('two_factor_auth', 'secret');
        $this->useKeys($this->newKey, [$this->oldKey]);

        $this->artisan('lesgo:rotate-encryption')->assertSuccessful()->expectsOutputToContain('DRY RUN');

        $this->assertSame($before, $this->raw('two_factor_auth', 'secret'));
    }

    public function test_apply_refuses_without_a_previous_key(): void
    {
        $this->useKeys($this->newKey);
        $this->artisan('lesgo:rotate-encryption', ['--apply' => true, '--force' => true])->assertFailed();
    }

    public function test_apply_refuses_when_the_current_key_is_also_listed_as_previous(): void
    {
        $this->useKeys($this->newKey, [$this->newKey]);
        $this->artisan('lesgo:rotate-encryption', ['--apply' => true, '--force' => true])->assertFailed();
    }

    public function test_apply_in_production_needs_the_backup_acknowledgement(): void
    {
        $this->useKeys($this->oldKey);
        $this->enrolledUser();
        $before = $this->raw('two_factor_auth', 'secret');
        $this->useKeys($this->newKey, [$this->oldKey]);
        $this->app['env'] = 'production';

        $this->artisan('lesgo:rotate-encryption', ['--apply' => true, '--force' => true])->assertFailed();
        $this->assertSame($before, $this->raw('two_factor_auth', 'secret'));

        $this->artisan('lesgo:rotate-encryption', ['--apply' => true, '--force' => true, '--i-have-a-backup' => true])->assertSuccessful();
        $this->assertNotSame($before, $this->raw('two_factor_auth', 'secret'));
    }

    public function test_verify_fails_until_everything_is_readable_with_the_current_key_alone(): void
    {
        $this->useKeys($this->oldKey);
        $this->enrolledUser();
        $this->useKeys($this->newKey, [$this->oldKey]);

        $this->artisan('lesgo:rotate-encryption', ['--verify' => true])->assertFailed();
        $this->artisan('lesgo:rotate-encryption', ['--apply' => true, '--force' => true])->assertSuccessful();
        $this->artisan('lesgo:rotate-encryption', ['--verify' => true])->assertSuccessful();
    }

    public function test_nothing_sensitive_reaches_the_output_or_the_log(): void
    {
        Log::spy();
        $this->useKeys($this->oldKey);
        [, $secret] = $this->enrolledUser();
        $cipher = DB::table('two_factor_auth')->value('secret');
        $this->useKeys($this->newKey, [$this->oldKey]);

        $out = '';
        foreach ([[], ['--apply' => true, '--force' => true], ['--verify' => true]] as $opts) {
            Artisan::call('lesgo:rotate-encryption', $opts);
            $out .= Artisan::output();
        }

        $newCipher = DB::table('two_factor_auth')->value('secret');
        foreach ([$this->oldKey, $this->newKey, substr($this->oldKey, 7), substr($this->newKey, 7), $secret,
            '09171234567', 'SYNTHETIC PAYOUT NAME', $cipher, $newCipher] as $needle) {
            $this->assertStringNotContainsString($needle, $out);
        }
        Log::shouldHaveReceived('info')->withArgs(function (...$args) use ($secret, $cipher, $newCipher) {
            $flat = json_encode($args);

            return ! str_contains($flat, $secret) && ! str_contains($flat, $cipher) && ! str_contains($flat, $newCipher)
                && ! str_contains($flat, substr($this->newKey, 7)) && ! str_contains($flat, substr($this->oldKey, 7));
        });
    }

    public function test_a_failing_run_prints_only_the_exception_class(): void
    {
        $this->useKeys($this->oldKey);
        [, $secret] = $this->enrolledUser();
        $this->useKeys($this->newKey, [$this->oldKey]);
        DB::beforeExecuting(function (string $query, array $bindings) use ($secret) {
            if (str_starts_with($query, 'update')) {
                throw new \RuntimeException('leak '.$secret.json_encode($bindings));
            }
        });

        Artisan::call('lesgo:rotate-encryption', ['--apply' => true, '--force' => true]);

        $this->assertStringContainsString('RuntimeException', Artisan::output());
        $this->assertStringNotContainsString($secret, Artisan::output());
        $this->assertStringNotContainsString('leak', Artisan::output());
    }

    public function test_a_second_concurrent_rotation_is_refused_on_postgresql(): void
    {
        if (DB::getDriverName() !== 'pgsql') {
            $this->markTestSkipped('Advisory locks need PostgreSQL.');
        }
        $cfg = config('database.connections.pgsql');
        $other = new \PDO(
            sprintf('pgsql:host=%s;port=%s;dbname=%s', $cfg['host'], $cfg['port'], $cfg['database']),
            $cfg['username'],
            $cfg['password'],
        );
        $lock = $other->prepare('SELECT pg_try_advisory_lock(hashtext(?))');
        $lock->execute([EncryptionRotation::LOCK_NAME]);
        $this->assertTrue((bool) $lock->fetchColumn());

        $this->useKeys($this->newKey, [$this->oldKey]);
        $this->artisan('lesgo:rotate-encryption', ['--apply' => true, '--force' => true])
            ->assertFailed()
            ->expectsOutputToContain('already running');

        $other->query('SELECT pg_advisory_unlock_all()');
    }
}
