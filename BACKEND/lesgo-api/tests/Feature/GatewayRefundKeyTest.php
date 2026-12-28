<?php

namespace Tests\Feature;

use App\Models\Order;
use App\Models\Payment;
use App\Models\PaymentRefund;
use App\Services\OrderCancellationService;
use Illuminate\Support\Facades\Queue;
use Illuminate\Support\Str;
use Tests\TestCase;

class GatewayRefundKeyTest extends TestCase
{
    /** payment_refunds.idempotency_key is a UUID column: PostgreSQL refuses other text, SQLite does not. */
    public function test_cancelling_a_gateway_payment_stores_a_uuid_refund_key(): void
    {
        Queue::fake();
        $order = Order::factory()->create(['payment_method' => 'gcash', 'payment_status' => 'paid']);
        Payment::create([
            'order_id' => $order->id,
            'customer_id' => $order->customer_id,
            'amount' => 137.5,
            'currency' => 'PHP',
            'method' => 'gcash',
            'status' => 'paid',
            'provider' => 'paymongo',
            'provider_reference' => 'pay_test_1',
        ]);

        OrderCancellationService::process($order);

        $this->assertTrue(Str::isUuid(PaymentRefund::sole()->idempotency_key));
    }
}
