<?php

namespace App\Console\Commands;

use App\Jobs\ProcessPaymentWebhookEventJob;
use App\Models\PaymentWebhookEvent;
use Illuminate\Console\Command;

class RetryPaymentWebhookEvents extends Command
{
    protected $signature = 'payments:retry-webhook-events {--older-than=2 : Only events waiting longer than this many minutes}';

    protected $description = 'Re-dispatch verified payment webhooks that were never processed (no worker, crash, or failed attempt)';

    public function handle(): int
    {
        $cutoff = now()->subMinutes((int) $this->option('older-than'));
        $count = 0;

        PaymentWebhookEvent::query()
            ->whereIn('status', [
                PaymentWebhookEvent::STATUS_RECEIVED,
                PaymentWebhookEvent::STATUS_FAILED,
                PaymentWebhookEvent::STATUS_PROCESSING, // stale claim from a dead worker
            ])
            ->where('attempts', '<', PaymentWebhookEvent::MAX_ATTEMPTS)
            ->where('updated_at', '<=', $cutoff)
            ->orderBy('id')
            ->limit(200)
            ->get()
            ->each(function (PaymentWebhookEvent $event) use (&$count) {
                ProcessPaymentWebhookEventJob::dispatch($event->id);
                $count++;
            });

        $this->info("Re-dispatched {$count} webhook event(s).");

        return self::SUCCESS;
    }
}
