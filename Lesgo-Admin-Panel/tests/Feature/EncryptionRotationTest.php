<?php

namespace Tests\Feature;

use App\Models\TwoFactorAuth;
use App\Models\User;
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
 * Key rotation for the ciphertext this app owns:
 *   two_factor_auths.secret  (Crypt::encryptString, admin TOTP secrets)
 * and, read-only for foreign rows, the legacy two_factor_auth table shared with the API
 * (the API encrypts those with its own key; they must never abort or be rewritten here).
 * Every record is synthetic and every key is generated per test.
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

    /** @return array{User, string} admin user and its TOTP secret */
    private function enrolledAdmin(): array
    {
        $user = User::factory()->create();
        $secret = (new Google2FA)->generateSecretKey();
        TwoFactorAuth::create([
            'user_id' => $user->id,
            'method' => 'totp',
            'secret' => Crypt::encryptString($secret),
            'is_enabled' => true,
            'enabled_at' => now(),
        ]);

        return [$user, $secret];
    }

    private function legacyRow(string $payload): void
    {
        DB::table('two_factor_auth')->insert([
            'user_id' => User::factory()->create()->id, 'method' => 'totp', 'secret' => $payload,
            'is_enabled' => false, 'created_at' => now(), 'updated_at' => now(),
        ]);
    }

    private function raw(string $table): array
    {
        return DB::table($table)->orderBy('id')->pluck('secret')->all();
    }

    // ---- behaviour --------------------------------------------------------------------------

    public function test_dry_run_reports_counts_and_changes_nothing(): void
    {
        $this->useKeys($this->oldKey);
        $this->enrolledAdmin();
        $this->enrolledAdmin();
        $before = $this->raw('two_factor_auths');

        $this->useKeys($this->newKey, [$this->oldKey]);
        $report = EncryptionRotation::fromConfig()->inspect();

        $this->assertSame(2, $report->table('two_factor_auths')['rotatable']);
        $this->assertSame(0, $report->totalCurrent());
        $this->assertSame($before, $this->raw('two_factor_auths'));
    }

    public function test_after_rotation_two_factor_works_with_only_the_new_key(): void
    {
        $this->useKeys($this->oldKey);
        [$user, $secret] = $this->enrolledAdmin();

        $this->useKeys($this->newKey, [$this->oldKey]);
        $this->assertSame(1, EncryptionRotation::fromConfig()->rotate()->totalRotated());

        $this->useKeys($this->newKey);   // the compromised key is gone
        $record = TwoFactorAuth::forUser($user->id, true);
        $this->assertSame($secret, $record->getTotpSecret());
        $this->assertTrue((new Google2FA)->verifyKey($record->getTotpSecret(), (new Google2FA)->getCurrentOtp($secret)));

        $this->expectException(DecryptException::class);
        $this->encrypterFor($this->oldKey)->decryptString(DB::table('two_factor_auths')->value('secret'));
    }

    public function test_payload_format_is_preserved_for_raw_and_serialised_values(): void
    {
        $this->useKeys($this->oldKey);
        $raw = $this->encrypterFor($this->oldKey)->encryptString('SYNTHETIC-RAW');
        $ser = $this->encrypterFor($this->oldKey)->encrypt('SYNTHETIC-SERIALISED');
        foreach ([$raw, $ser] as $payload) {
            DB::table('two_factor_auths')->insert([
                'user_id' => User::factory()->create()->id, 'method' => 'totp', 'secret' => $payload,
                'is_enabled' => false, 'created_at' => now(), 'updated_at' => now(),
            ]);
        }

        $this->useKeys($this->newKey, [$this->oldKey]);
        EncryptionRotation::fromConfig()->rotate();

        [$a, $b] = $this->raw('two_factor_auths');
        $this->assertSame('SYNTHETIC-RAW', $this->encrypterFor($this->newKey)->decryptString($a));
        $this->assertSame('SYNTHETIC-SERIALISED', $this->encrypterFor($this->newKey)->decrypt($b));
    }

    public function test_second_run_is_a_no_op(): void
    {
        $this->useKeys($this->oldKey);
        $this->enrolledAdmin();
        $this->useKeys($this->newKey, [$this->oldKey]);
        EncryptionRotation::fromConfig()->rotate();
        $after = $this->raw('two_factor_auths');

        $second = EncryptionRotation::fromConfig()->rotate();

        $this->assertSame(0, $second->totalRotated());
        $this->assertSame(1, $second->totalCurrent());
        $this->assertSame($after, $this->raw('two_factor_auths'));
    }

    public function test_an_unreadable_row_in_the_owned_table_aborts_and_changes_nothing(): void
    {
        $this->useKeys($this->oldKey);
        $this->enrolledAdmin();
        DB::table('two_factor_auths')->insert([
            'user_id' => User::factory()->create()->id, 'method' => 'totp',
            'secret' => $this->encrypterFor($this->makeKey())->encryptString('SYNTHETIC-FOREIGN'),
            'is_enabled' => false, 'created_at' => now(), 'updated_at' => now(),
        ]);
        $before = $this->raw('two_factor_auths');
        $this->useKeys($this->newKey, [$this->oldKey]);

        $this->expectException(EncryptionRotationAborted::class);
        try {
            EncryptionRotation::fromConfig()->rotate();
        } finally {
            $this->assertSame($before, $this->raw('two_factor_auths'));
        }
    }

    public function test_rows_of_the_shared_legacy_table_that_this_app_cannot_read_are_foreign_not_errors(): void
    {
        $this->useKeys($this->oldKey);
        $this->enrolledAdmin();
        $apiRow = $this->encrypterFor($this->makeKey())->encrypt('SYNTHETIC-API-USER-SECRET');   // API key, API format
        $this->legacyRow($apiRow);
        $this->legacyRow($this->encrypterFor($this->oldKey)->encrypt('SYNTHETIC-OURS'));          // readable by an old key
        $this->useKeys($this->newKey, [$this->oldKey]);

        $report = EncryptionRotation::fromConfig()->rotate();

        $this->assertSame(1, $report->foreignUndecryptable());
        $this->assertSame(0, $report->strictUndecryptable());
        $this->assertSame(2, $report->totalRotated());
        $this->assertContains($apiRow, $this->raw('two_factor_auth'));
        $this->assertSame('SYNTHETIC-OURS', $this->encrypterFor($this->newKey)->decrypt($this->raw('two_factor_auth')[1]));
    }

    public function test_rotation_is_reversible_by_swapping_the_keys(): void
    {
        $this->useKeys($this->oldKey);
        [$user, $secret] = $this->enrolledAdmin();
        $this->useKeys($this->newKey, [$this->oldKey]);
        EncryptionRotation::fromConfig()->rotate();

        $this->useKeys($this->oldKey, [$this->newKey]);
        EncryptionRotation::fromConfig()->rotate();

        $this->useKeys($this->oldKey);
        $this->assertSame($secret, TwoFactorAuth::forUser($user->id, true)->getTotpSecret());
    }

    public function test_a_database_error_mid_run_rolls_back_every_table(): void
    {
        $this->useKeys($this->oldKey);
        $this->enrolledAdmin();
        $this->legacyRow($this->encrypterFor($this->oldKey)->encrypt('SYNTHETIC-OURS'));
        $before = $this->raw('two_factor_auths');
        $this->useKeys($this->newKey, [$this->oldKey]);

        DB::beforeExecuting(function (string $query, array $bindings) {
            if (str_starts_with($query, 'update "two_factor_auth"')) {
                throw new \RuntimeException('simulated failure '.json_encode($bindings));
            }
        });

        $this->artisan('lesgo:rotate-encryption', ['--apply' => true, '--force' => true])->assertFailed();
        $this->assertSame($before, $this->raw('two_factor_auths'));
    }

    // ---- command, output and logs -----------------------------------------------------------

    public function test_command_defaults_to_a_dry_run(): void
    {
        $this->useKeys($this->oldKey);
        $this->enrolledAdmin();
        $before = $this->raw('two_factor_auths');
        $this->useKeys($this->newKey, [$this->oldKey]);

        $this->artisan('lesgo:rotate-encryption')->assertSuccessful()->expectsOutputToContain('DRY RUN');

        $this->assertSame($before, $this->raw('two_factor_auths'));
    }

    public function test_apply_refuses_without_a_previous_key_or_with_a_duplicated_one(): void
    {
        $this->useKeys($this->newKey);
        $this->artisan('lesgo:rotate-encryption', ['--apply' => true, '--force' => true])->assertFailed();

        $this->useKeys($this->newKey, [$this->newKey]);
        $this->artisan('lesgo:rotate-encryption', ['--apply' => true, '--force' => true])->assertFailed();
    }

    public function test_apply_in_production_needs_the_backup_acknowledgement(): void
    {
        $this->useKeys($this->oldKey);
        $this->enrolledAdmin();
        $before = $this->raw('two_factor_auths');
        $this->useKeys($this->newKey, [$this->oldKey]);
        $this->app['env'] = 'production';

        $this->artisan('lesgo:rotate-encryption', ['--apply' => true, '--force' => true])->assertFailed();
        $this->assertSame($before, $this->raw('two_factor_auths'));

        $this->artisan('lesgo:rotate-encryption', ['--apply' => true, '--force' => true, '--i-have-a-backup' => true])->assertSuccessful();
        $this->assertNotSame($before, $this->raw('two_factor_auths'));
    }

    public function test_verify_fails_until_the_current_key_alone_reads_everything(): void
    {
        $this->useKeys($this->oldKey);
        $this->enrolledAdmin();
        $this->useKeys($this->newKey, [$this->oldKey]);

        $this->artisan('lesgo:rotate-encryption', ['--verify' => true])->assertFailed();
        $this->artisan('lesgo:rotate-encryption', ['--apply' => true, '--force' => true])->assertSuccessful();
        $this->artisan('lesgo:rotate-encryption', ['--verify' => true])->assertSuccessful();
    }

    public function test_nothing_sensitive_reaches_the_output_or_the_log(): void
    {
        Log::spy();
        $this->useKeys($this->oldKey);
        [, $secret] = $this->enrolledAdmin();
        $cipher = DB::table('two_factor_auths')->value('secret');
        $this->useKeys($this->newKey, [$this->oldKey]);

        $out = '';
        foreach ([[], ['--apply' => true, '--force' => true], ['--verify' => true]] as $opts) {
            Artisan::call('lesgo:rotate-encryption', $opts);
            $out .= Artisan::output();
        }

        $newCipher = DB::table('two_factor_auths')->value('secret');
        foreach ([$this->oldKey, $this->newKey, substr($this->oldKey, 7), substr($this->newKey, 7), $secret, $cipher, $newCipher] as $needle) {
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
        [, $secret] = $this->enrolledAdmin();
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
