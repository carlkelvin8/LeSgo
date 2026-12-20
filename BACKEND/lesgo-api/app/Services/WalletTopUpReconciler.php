<?php

namespace App\Services;

use App\Models\WalletTopUp;
use Carbon\CarbonInterface;
use Illuminate\Support\Facades\Log;

/**
 * Settles LesPay top-ups that were paid at the gateway but never credited.
 *
 * The wallet is normally credited by the payment webhook or by the app
 * confirming the checkout. When both are missed (the merchant app never
 * confirmed, or PayMongo only sent a payment.paid event the webhook could not
 * match) the money was taken but the top-up stays "pending". This asks the
 * gateway for the checkout's real status and credits the wallet once.
 */
class WalletTopUpReconciler
{
    public const RESULT_PAID = 'paid';

    public const RESULT_FAILED = 'failed';

    public const RESULT_PENDING = 'pending';

    public const RESULT_SKIPPED = 'skipped';

    public function __construct(private PaymentGatewayManager $gateway) {}

    /**
     * Check one pending top-up against its gateway and settle it.
     *
     * @throws \Throwable when the gateway cannot be reached
     */
    public function reconcile(WalletTopUp $topUp): string
    {
        if ($topUp->status !== 'pending') {
            return self::RESULT_SKIPPED;
        }

        $provider = strtolower((string) $topUp->provider);
        $reference = $topUp->gateway_reference ?: $topUp->xendit_invoice_id;

        if (! $reference || ! in_array($provider, ['paymongo', 'xendit'], true)) {
            return self::RESULT_SKIPPED;
        }

        $invoice = $this->gateway->getInvoice($reference, $provider);
        $status = $this->gateway->normalizeInvoiceStatus($invoice, $provider);

        if ($status === 'paid') {
            if (! $this->amountMatches($topUp, $invoice)) {
                Log::critical('LesPay top-up reconcile: gateway amount does not match the top-up; not crediting', [
                    'top_up_id' => $topUp->id,
                    'expected_total' => (float) $topUp->total_charged,
                    'gateway_amount' => $invoice['amount'] ?? null,
                ]);

                return self::RESULT_PENDING;
            }

            if (WalletService::creditTopUpOnce($topUp)) {
                self::notifyCredited($topUp);
                Log::info('LesPay top-up reconciled from gateway', [
                    'top_up_id' => $topUp->id,
                    'user_id' => $topUp->user_id,
                    'amount' => (float) $topUp->amount,
                ]);
            }

            return self::RESULT_PAID;
        }

        if (in_array($status, ['failed', 'refunded'], true)) {
            WalletTopUp::whereKey($topUp->id)->where('status', 'pending')->update(['status' => 'failed']);

            return self::RESULT_FAILED;
        }

        return self::RESULT_PENDING;
    }

    /**
     * Settle a user's recent pending top-ups. Never throws: a gateway hiccup
     * must not break the wallet screen that triggered it.
     */
    public function reconcileForUser(int $userId, int $limit = 3): int
    {
        $settled = 0;

        $topUps = WalletTopUp::query()
            ->where('user_id', $userId)
            ->where('status', 'pending')
            ->where('created_at', '>=', now()->subDays(30))
            ->orderByDesc('id')
            ->limit($limit)
            ->get();

        foreach ($topUps as $topUp) {
            if ($this->reconcileQuietly($topUp) === self::RESULT_PAID) {
                $settled++;
            }
        }

        return $settled;
    }

    /**
     * Settle pending top-ups created since the given time (scheduled sweep).
     *
     * @return array<string, int> count per result
     */
    public function reconcilePending(CarbonInterface $since, int $limit = 200): array
    {
        $counts = [
            self::RESULT_PAID => 0,
            self::RESULT_FAILED => 0,
            self::RESULT_PENDING => 0,
            self::RESULT_SKIPPED => 0,
            'error' => 0,
        ];

        WalletTopUp::query()
            ->where('status', 'pending')
            ->where('created_at', '>=', $since)
            // Give the payer a minute in checkout before polling the gateway.
            ->where('created_at', '<=', now()->subMinute())
            ->orderBy('id')
            ->limit($limit)
            ->get()
            ->each(function (WalletTopUp $topUp) use (&$counts) {
                $counts[$this->reconcileQuietly($topUp)]++;
            });

        return $counts;
    }

    public static function notifyCredited(WalletTopUp $topUp): void
    {
        // The wallet is already credited; a failed notification must not undo it.
        try {
            NotificationService::send(
                user: $topUp->user_id,
                type: 'wallet.topup',
                title: 'LesPay Top-up Successful',
                body: '₱'.number_format((float) $topUp->amount, 2).' has been added to your wallet.',
                data: [
                    'wallet_top_up_id' => $topUp->id,
                    'amount' => $topUp->amount,
                ],
                channel: 'push'
            );
        } catch (\Throwable $e) {
            Log::warning('LesPay top-up notification failed (wallet already credited)', [
                'top_up_id' => $topUp->id,
                'error' => $e->getMessage(),
            ]);
        }
    }

    private function reconcileQuietly(WalletTopUp $topUp): string
    {
        try {
            return $this->reconcile($topUp);
        } catch (\Throwable $e) {
            Log::warning('LesPay top-up reconcile failed', [
                'top_up_id' => $topUp->id,
                'provider' => $topUp->provider,
                'error' => $e->getMessage(),
            ]);

            return 'error';
        }
    }

    /**
     * The gateway must have charged what this top-up was created for. A
     * checkout without a readable amount is accepted: we created it ourselves.
     *
     * @param  array<string, mixed>  $invoice
     */
    private function amountMatches(WalletTopUp $topUp, array $invoice): bool
    {
        $gatewayAmount = $invoice['amount'] ?? null;
        $expected = (float) ($topUp->total_charged ?: $topUp->amount);

        if (! is_numeric($gatewayAmount) || (float) $gatewayAmount <= 0 || $expected <= 0) {
            return true;
        }

        return (int) round((float) $gatewayAmount * 100) === (int) round($expected * 100);
    }
}
