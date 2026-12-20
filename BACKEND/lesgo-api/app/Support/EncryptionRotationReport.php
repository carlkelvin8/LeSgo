<?php

namespace App\Support;

/**
 * Counts only. Never holds keys, plaintext, ciphertext or row contents.
 */
final class EncryptionRotationReport
{
    /** @var array<string, array{total:int,current:int,rotatable:int,undecryptable:int,rotated:int,strict:bool,missing:bool}> */
    private array $tables = [];

    public function start(string $table, bool $strict, bool $missing = false): void
    {
        $this->tables[$table] = [
            'total' => 0, 'current' => 0, 'rotatable' => 0, 'undecryptable' => 0, 'rotated' => 0,
            'strict' => $strict, 'missing' => $missing,
        ];
    }

    public function count(string $table, string $status): void
    {
        $this->tables[$table]['total']++;
        $this->tables[$table][$status]++;
    }

    public function rotated(string $table): void
    {
        $this->tables[$table]['rotated']++;
    }

    /** @return array{total:int,current:int,rotatable:int,undecryptable:int,rotated:int,strict:bool,missing:bool} */
    public function table(string $table): array
    {
        return $this->tables[$table];
    }

    /** @return array<string, array<string, int|bool>> */
    public function tables(): array
    {
        return $this->tables;
    }

    public function totalCurrent(): int
    {
        return $this->sum('current');
    }

    public function totalRotatable(): int
    {
        return $this->sum('rotatable');
    }

    public function totalRotated(): int
    {
        return $this->sum('rotated');
    }

    /** Rows no configured key can read, in tables that must be fully readable. */
    public function strictUndecryptable(): int
    {
        $n = 0;
        foreach ($this->tables as $t) {
            $n += $t['strict'] ? $t['undecryptable'] : 0;
        }

        return $n;
    }

    /** Rows no configured key can read, in tables shared with another app (not an error here). */
    public function foreignUndecryptable(): int
    {
        $n = 0;
        foreach ($this->tables as $t) {
            $n += $t['strict'] ? 0 : $t['undecryptable'];
        }

        return $n;
    }

    private function sum(string $field): int
    {
        return array_sum(array_column($this->tables, $field));
    }
}
