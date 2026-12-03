<?php

namespace App\Jobs;

use App\Models\PaymentWebhookEvent;
use Illuminate\Bus\Queueable;
use Illuminate\Contracts\Queue\ShouldQueue;
use Illuminate\Foundation\Bus\Dispatchable;
use Illuminate\Queue\InteractsWithQueue;
use Illuminate\Queue\SerializesModels;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Log;

/**
 * Durable, retrying wrapper around ProcessPaymentWebhookJob.
 *
 * The verified webhook is stored first (PaymentWebhookEvent), so a crash, a
 * missing worker or a deploy mid-flight can never lose a payment: the event row
 * survives and the sweeper (`payments:retry-webhook-events`) re-dispatches it.
 * Financial effects stay idempotent inside ProcessPaymentWebhookJob itself.
 */
class ProcessPaymentWebhookEventJob implements ShouldQueue
{
    use Dispatchable, InteractsWithQueue, Queueable, SerializesModels;

    public int $tries = 5;

    /** @var list<int> seconds between retries */
    public array $backoff = [30, 120, 600, 1800];

    public function __construct(public int $eventId) {}

    public function handle(): void
    {
        // Claim the event so two workers can't process it at the same time.
        $event = DB::transaction(function () {
            $event = PaymentWebhookEvent::whereKey($this->eventId)->lockForUpdate()->first();

            if (! $event || $event->status === PaymentWebhookEvent::STATUS_PROCESSED) {
                return null;
            }

            if ($event->status === PaymentWebhookEvent::STATUS_PROCESSING
                && $event->updated_at?->gt(now()->subMinutes(5))) {
                return null; // another worker is on it
            }

            $event->forceFill([
                'status' => PaymentWebhookEvent::STATUS_PROCESSING,
                'attempts' => $event->attempts + 1,
            ])->save();

            return $event;
        });

        if (! $event) {
            return;
        }

        try {
            (new ProcessPaymentWebhookJob($event->provider, $event->payload))->handle();

            $event->forceFill([
                'status' => PaymentWebhookEvent::STATUS_PROCESSED,
                'processed_at' => now(),
                'last_error' => null,
            ])->save();
        } catch (\Throwable $e) {
            $event->forceFill([
                'status' => PaymentWebhookEvent::STATUS_FAILED,
                'last_error' => mb_substr(get_class($e).': '.$e->getMessage(), 0, 1000),
            ])->save();

            Log::error('Payment webhook event processing failed', [
                'event_id' => $event->id,
                'provider' => $event->provider,
                'attempts' => $event->attempts,
                'exception' => get_class($e),
            ]);

            throw $e; // let the queue back off and retry
        }
    }
}
