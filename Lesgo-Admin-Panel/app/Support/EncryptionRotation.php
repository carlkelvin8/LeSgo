<?php

namespace App\Support;

use Illuminate\Contracts\Encryption\DecryptException;
use Illuminate\Encryption\Encrypter;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Re-encrypts every ciphertext column of this app with the current APP_KEY so that the previous
 * (compromised) keys in APP_PREVIOUS_KEYS can be removed.
 *
 *  - Format preserving: payloads are decrypted and re-encrypted WITHOUT (un)serialising, so values written
 *    by encrypt() and by Crypt::encryptString() / the `encrypted:*` casts keep their exact stored form.
 *  - One database transaction for every table, row locks, advisory lock (PostgreSQL) so two runs cannot overlap.
 *  - Idempotent: a row the current key already reads is left alone.
 *  - Self-checking: inside the transaction every rewritten row is read back and compared by hash.
 *  - Silent: only counts and table names leave this class. Keys, plaintext and ciphertext never do.
 */
final class EncryptionRotation
{
    public const LOCK_NAME = 'lesgo:encryption-rotation';

    private const CHUNK = 500;

    /**
     * Every column of this app that holds ciphertext: [table, primary key, column, must be fully readable].
     * Found by searching for encrypted casts, Crypt::, encrypt()/decrypt(); keep in sync when adding one.
     *
     * two_factor_auths is this app's table. The legacy two_factor_auth table is shared with the API, which
     * encrypts its rows with its own APP_KEY: rows this app cannot read are reported as "other app" and are
     * never rewritten or treated as an error. The API's own rotation handles them.
     */
    public const TARGETS = [
        ['two_factor_auths', 'id', 'secret', true],
        ['two_factor_auth', 'id', 'secret', false],
    ];

    private bool $allowUndecryptable = false;

    /**
     * @param  list<Encrypter>  $previous
     * @param  list<array{0:string,1:string,2:string,3:bool}>  $targets
     */
    public function __construct(
        private readonly Encrypter $current,
        private readonly array $previous,
        private readonly array $targets = self::TARGETS,
    ) {}

    public static function fromConfig(): self
    {
        $cipher = (string) config('app.cipher');
        $make = static fn (string $key): Encrypter => new Encrypter(self::parseKey($key), $cipher);

        return new self(
            $make((string) config('app.key')),
            array_values(array_map($make, array_filter((array) config('app.previous_keys', []), 'strlen'))),
            self::TARGETS,
        );
    }

    public function allowUndecryptable(bool $allow = true): static
    {
        $this->allowUndecryptable = $allow;

        return $this;
    }

    public function previousKeyCount(): int
    {
        return count($this->previous);
    }

    public function currentKeyIsAlsoPrevious(): bool
    {
        foreach ($this->previous as $p) {
            if (hash_equals($this->current->getKey(), $p->getKey())) {
                return true;
            }
        }

        return false;
    }

    /** Short one-way identifiers so an operator can tell keys apart without seeing them. */
    public function fingerprints(): array
    {
        $fp = static fn (Encrypter $e): string => substr(hash('sha256', $e->getKey()), 0, 8);

        return ['current' => $fp($this->current), 'previous' => array_map($fp, $this->previous)];
    }

    /** Read-only: classify every row. */
    public function inspect(): EncryptionRotationReport
    {
        $report = new EncryptionRotationReport;
        foreach ($this->targets as [$table, $pk, $column, $strict]) {
            $this->scan($report, $table, $pk, $column, $strict, false, $unused);
        }

        return $report;
    }

    /** Rewrite every row the previous keys can read. All or nothing. */
    public function rotate(): EncryptionRotationReport
    {
        if ($this->previousKeyCount() === 0) {
            throw new EncryptionRotationAborted('APP_PREVIOUS_KEYS is empty: there is nothing to rotate away from.');
        }
        if ($this->currentKeyIsAlsoPrevious()) {
            throw new EncryptionRotationAborted('The current APP_KEY is also listed in APP_PREVIOUS_KEYS.');
        }

        $before = $this->inspect();
        if (! $this->allowUndecryptable && $before->strictUndecryptable() > 0) {
            throw new EncryptionRotationAborted(
                $before->strictUndecryptable().' row(s) cannot be read by any configured key; nothing was changed.'
            );
        }

        $cacheLock = null;
        if (DB::getDriverName() !== 'pgsql') {
            $cacheLock = Cache::lock(self::LOCK_NAME, 900);
            if (! $cacheLock->get()) {
                throw new EncryptionRotationAborted('Another rotation is already running.');
            }
        }

        try {
            return DB::transaction(function (): EncryptionRotationReport {
                $this->takeDatabaseLock();
                $report = new EncryptionRotationReport;
                $expected = [];
                foreach ($this->targets as [$table, $pk, $column, $strict]) {
                    $this->scan($report, $table, $pk, $column, $strict, true, $expected);
                }
                $this->verifyWritten($expected);

                return $report;
            });
        } finally {
            $cacheLock?->release();
        }
    }

    private function takeDatabaseLock(): void
    {
        if (DB::getDriverName() !== 'pgsql') {
            return;
        }
        $row = DB::selectOne('select pg_try_advisory_xact_lock(hashtext(?)) as ok', [self::LOCK_NAME]);
        if (! filter_var($row->ok, FILTER_VALIDATE_BOOLEAN)) {
            throw new EncryptionRotationAborted('Another rotation is already running.');
        }
    }

    /**
     * @param  array<string, array<int|string, string>>|null  $expected  table => [pk => sha256 of the plaintext]
     */
    private function scan(
        EncryptionRotationReport $report,
        string $table,
        string $pk,
        string $column,
        bool $strict,
        bool $write,
        ?array &$expected,
    ): void {
        if (! Schema::hasTable($table) || ! Schema::hasColumn($table, $column)) {
            $report->start($table, $strict, missing: true);

            return;
        }
        $report->start($table, $strict);

        $last = null;
        while (true) {
            $query = DB::table($table)->whereNotNull($column)->where($column, '<>', '')->orderBy($pk)->limit(self::CHUNK);
            if ($last !== null) {
                $query->where($pk, '>', $last);
            }
            if ($write) {
                $query->lockForUpdate();
            }
            $rows = $query->get([$pk, $column]);
            if ($rows->isEmpty()) {
                return;
            }

            foreach ($rows as $row) {
                [$status, $plain] = $this->classify((string) $row->{$column});
                $report->count($table, $status);

                if ($status === 'undecryptable' && $write && $strict && ! $this->allowUndecryptable) {
                    throw new EncryptionRotationAborted('A row in '.$table.' cannot be read by any configured key.');
                }
                if ($status !== 'rotatable' || ! $write) {
                    continue;
                }

                $changed = DB::table($table)
                    ->where($pk, $row->{$pk})
                    ->where($column, $row->{$column})
                    ->update([$column => $this->current->encrypt($plain, false)]);
                if ($changed !== 1) {
                    throw new EncryptionRotationAborted('A row in '.$table.' changed while it was being rotated.');
                }
                $expected[$table][$column][$row->{$pk}] = hash('sha256', $plain, true);
                $report->rotated($table);
            }
            $last = $rows->last()->{$pk};
        }
    }

    /** @return array{0:'current'|'rotatable'|'undecryptable',1:?string} */
    private function classify(string $payload): array
    {
        try {
            $this->current->decrypt($payload, false);

            return ['current', null];
        } catch (DecryptException) {
        }
        foreach ($this->previous as $old) {
            try {
                return ['rotatable', $old->decrypt($payload, false)];
            } catch (DecryptException) {
            }
        }

        return ['undecryptable', null];
    }

    /** Inside the transaction: every rewritten row reads back with the current key alone and holds the same plaintext. */
    private function verifyWritten(array $expected): void
    {
        foreach ($this->targets as [$table, $pk, $column]) {
            foreach ($expected[$table][$column] ?? [] as $id => $digest) {
                $stored = (string) DB::table($table)->where($pk, $id)->value($column);
                try {
                    $plain = $this->current->decrypt($stored, false);
                } catch (DecryptException) {
                    throw new EncryptionRotationAborted('Read-back check failed in '.$table.'; rolled back.');
                }
                if (! hash_equals($digest, hash('sha256', $plain, true))) {
                    throw new EncryptionRotationAborted('Read-back check failed in '.$table.'; rolled back.');
                }
            }
        }
    }

    private static function parseKey(string $key): string
    {
        if (str_starts_with($key, 'base64:')) {
            return (string) base64_decode(substr($key, 7), true);
        }

        return $key;
    }
}
