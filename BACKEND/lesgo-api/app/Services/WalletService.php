<?php

namespace App\Services;

use App\Models\User;
use App\Models\Wallet;
use App\Models\WalletTopUp;
use App\Models\WalletTransaction;
use Illuminate\Support\Facades\DB;

class WalletService
{
    /**
     * Retries for PostgreSQL deadlocks (40P01) / serialization failures (40001). Laravel only retries a
     * top-level transaction and only for those errors; the closure is fully rolled back first, so a
     * retry cannot apply a credit or debit twice. Inside an outer transaction no retry happens.
     */
    private const DEADLOCK_RETRIES = 3;

    public static function credit(
        User $user,
        float $amount,
        string $description,
        ?string $sourceType = null,
        ?int $sourceId = null,
        ?string $idempotencyKey = null,
    ): WalletTransaction {
        // DB work isolated — cache cleared AFTER commit so an error never rolls back the payment.
        $transaction = DB::transaction(function () use ($user, $amount, $description, $sourceType, $sourceId, $idempotencyKey) {
            $wallet = self::lockWalletForUser($user);
            $before = (float) $wallet->balance;

            $wallet->increment('balance', $amount);
            $wallet->refresh();

            return WalletTransaction::create([
                'wallet_id' => $wallet->id,
                'type' => 'credit',
                'source_type' => $sourceType,
                'source_id' => $sourceId,
                'idempotency_key' => $idempotencyKey,
                'amount' => $amount,
                'balance_before' => $before,
                'balance_after' => (float) $wallet->balance,
                'description' => $description,
                'created_by' => $user->id,
            ]);
        }, self::DEADLOCK_RETRIES);

        // Safe to fail — stale cache will just expire on its own.
        try {
            CacheService::forgetByPattern("wallets:user:{$user->id}:*");
        } catch (\Throwable) {
        }

        return $transaction;
    }

    public static function debit(
        User $user,
        float $amount,
        string $description,
        ?string $sourceType = null,
        ?int $sourceId = null,
    ): WalletTransaction {
        $transaction = DB::transaction(function () use ($user, $amount, $description, $sourceType, $sourceId) {
            $wallet = self::lockWalletForUser($user);
            $before = (float) $wallet->balance;

            if ($before < $amount) {
                throw new \RuntimeException('Insufficient wallet balance.');
            }

            $wallet->decrement('balance', $amount);
            $wallet->refresh();

            return WalletTransaction::create([
                'wallet_id' => $wallet->id,
                'type' => 'debit',
                'source_type' => $sourceType,
                'source_id' => $sourceId,
                'amount' => $amount,
                'balance_before' => $before,
                'balance_after' => (float) $wallet->balance,
                'description' => $description,
                'created_by' => $user->id,
            ]);
        }, self::DEADLOCK_RETRIES);

        try {
            CacheService::forgetByPattern("wallets:user:{$user->id}:*");
        } catch (\Throwable) {
        }

        return $transaction;
    }

    public static function completeTopUp(WalletTopUp $topUp): bool
    {
        self::creditTopUpOnce($topUp);

        return true;
    }

    /**
     * Credit a paid top-up exactly once. Returns true only for the call that
     * actually credited the wallet, so callers can notify the user once.
     */
    public static function creditTopUpOnce(WalletTopUp $topUp): bool
    {
        if ($topUp->isPaid()) {
            return false;
        }

        $userId = $topUp->user_id;
        $credited = false;

        DB::transaction(function () use ($topUp, &$credited) {
            $locked = WalletTopUp::whereKey($topUp->id)->lockForUpdate()->first();

            if (! $locked || $locked->isPaid()) {
                return;
            }

            self::credit(
                $locked->user,
                (float) $locked->amount,
                'LesPay top-up via '.self::providerLabel($locked->provider ?? null),
                WalletTopUp::class,
                $locked->id,
            );

            $locked->update([
                'status' => 'paid',
                'paid_at' => now(),
            ]);

            $credited = true;
        }, self::DEADLOCK_RETRIES);

        // Clear cache outside the transaction.
        try {
            CacheService::forgetByPattern("wallets:user:{$userId}:*");
        } catch (\Throwable) {
        }

        return $credited;
    }

    private static function providerLabel(?string $provider): string
    {
        return match (strtolower((string) $provider)) {
            'paymongo' => 'PayMongo',
            'xendit', '' => 'Xendit',
            default => ucfirst(strtolower((string) $provider)),
        };
    }

    private static function lockWalletForUser(User $user): Wallet
    {
        $wallet = Wallet::query()
            ->where('user_id', $user->id)
            ->lockForUpdate()
            ->first();

        if ($wallet) {
            return $wallet;
        }

        return WalletValidationService::ensureWalletExists($user);
    }
}
