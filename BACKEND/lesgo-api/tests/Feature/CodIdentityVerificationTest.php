<?php

namespace Tests\Feature;

use App\Models\DocumentVerification;
use App\Models\Order;
use App\Models\Service;
use App\Models\User;
use App\Models\Wallet;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Http\UploadedFile;
use Illuminate\Support\Facades\Queue;
use Laravel\Sanctum\Sanctum;
use Tests\TestCase;

/** Cash on Delivery stays locked until an admin approves the customer's ID. */
class CodIdentityVerificationTest extends TestCase
{
    use RefreshDatabase;

    private Service $service;

    protected function setUp(): void
    {
        parent::setUp();
        Queue::fake();
        config(['checkout.cod_requires_verified_id' => true]);
        $this->service = Service::factory()->create(['code' => 'LESGO']);
    }

    private function customer(float $balance = 0.0): User
    {
        $user = User::factory()->create(['role' => 'customer']);
        Wallet::updateOrCreate(['user_id' => $user->id], ['balance' => $balance, 'currency' => 'PHP']);
        Sanctum::actingAs($user);

        return $user;
    }

    private function idDocument(User $user, string $status, array $extra = []): DocumentVerification
    {
        return DocumentVerification::create(array_merge([
            'user_id' => $user->id,
            'document_type' => 'valid_id',
            'document_number' => 'ID-123',
            'document_urls' => ['https://example.test/front.jpg'],
            'status' => $status,
            'submitted_at' => now(),
        ], $extra));
    }

    private function book(?string $method)
    {
        $payload = [
            'service_id' => $this->service->id,
            'pickup' => ['address' => '123 Rizal St', 'lat' => 14.5995, 'lng' => 120.9842],
            'dropoff' => ['address' => '456 Mabini Ave', 'lat' => 14.6090, 'lng' => 121.0000],
            'estimated_distance_m' => 5000,
        ];
        if ($method !== null) {
            $payload['payment_method'] = $method;
        }

        return $this->postJson('/api/v1/orders', $payload);
    }

    public function test_customer_without_an_id_cannot_pay_cash(): void
    {
        $this->customer();

        $this->book('cash')
            ->assertStatus(422)
            ->assertJsonPath('message', 'Verify your ID to unlock Cash on Delivery. In the meantime, please pay with LesPay.')
            ->assertJsonValidationErrors('payment_method');

        $this->assertSame(0, Order::count());
    }

    public function test_leaving_out_the_payment_method_does_not_bypass_the_rule(): void
    {
        $this->customer();

        $this->book(null)->assertStatus(422)->assertJsonValidationErrors('payment_method');
        $this->assertSame(0, Order::count());
    }

    public function test_each_unverified_state_explains_itself_and_points_to_lespay(): void
    {
        $cases = [
            ['pending', [], 'While waiting for verification, please pay with LesPay.'],
            ['under_review', [], 'While waiting for verification, please pay with LesPay.'],
            ['rejected', [], 'Your ID was not approved.'],
            ['expired', [], 'Your ID has expired.'],
            ['approved', ['expires_at' => now()->subDay()], 'Your ID has expired.'],
        ];

        foreach ($cases as [$status, $extra, $expected]) {
            $user = $this->customer();
            $this->idDocument($user, $status, $extra);

            $response = $this->book('cash')->assertStatus(422);

            $this->assertStringContainsString($expected, $response->json('message'), $status);
            // The apps drop server messages of 160 characters or more.
            $this->assertLessThan(160, strlen($response->json('message')), $status);
        }

        $this->assertSame(0, Order::count());
    }

    public function test_an_approved_id_or_drivers_license_unlocks_cash(): void
    {
        foreach (['valid_id', 'drivers_license'] as $type) {
            $user = $this->customer();
            $this->idDocument($user, 'approved', ['document_type' => $type, 'expires_at' => now()->addYear()]);

            $this->book('cash')->assertCreated()->assertJsonPath('data.payment_method', 'cash');
        }
    }

    public function test_other_approved_documents_are_not_proof_of_identity(): void
    {
        $user = $this->customer();
        $this->idDocument($user, 'approved', ['document_type' => 'barangay_clearance']);

        $this->book('cash')->assertStatus(422);
    }

    public function test_a_later_rejected_upload_does_not_lock_an_already_verified_customer(): void
    {
        $user = $this->customer();
        $this->idDocument($user, 'approved');
        $this->idDocument($user, 'rejected', ['document_type' => 'drivers_license']);

        $this->book('cash')->assertCreated();
    }

    public function test_someone_elses_approved_id_does_not_count(): void
    {
        $this->idDocument(User::factory()->create(['role' => 'customer']), 'approved');
        $this->customer();

        $this->book('cash')->assertStatus(422);
    }

    public function test_unverified_customer_can_pay_with_lespay_while_waiting(): void
    {
        $user = $this->customer(1000);
        $this->idDocument($user, 'pending');

        $this->book('wallet')->assertCreated()->assertJsonPath('data.payment_status', 'paid');

        $this->assertLessThan(1000, (float) Wallet::where('user_id', $user->id)->value('balance'));
    }

    public function test_unverified_customer_with_an_empty_wallet_gets_no_order(): void
    {
        $this->customer(0);

        $this->book('wallet')->assertStatus(422);
        $this->assertSame(0, Order::count());
    }

    public function test_online_payment_stays_available_to_unverified_customers(): void
    {
        $this->customer();

        $this->book('xendit')->assertCreated();
    }

    public function test_merchants_are_not_gated(): void
    {
        Sanctum::actingAs(User::factory()->create(['role' => 'partner_admin']));

        $response = $this->book('cash');

        $this->assertArrayNotHasKey('payment_method', $response->json('errors') ?? []);
    }

    public function test_the_rule_can_be_switched_off(): void
    {
        config(['checkout.cod_requires_verified_id' => false]);
        $this->customer();

        $this->book('cash')->assertCreated();
        $this->getJson('/api/v1/documents/verification-status')
            ->assertJsonPath('data.cod_available', true)
            ->assertJsonPath('data.identity_status', 'not_submitted');
    }

    public function test_reordering_a_cash_order_is_gated_too(): void
    {
        $user = $this->customer();
        $document = $this->idDocument($user, 'approved');
        $orderId = $this->book('cash')->assertCreated()->json('data.id');
        Order::whereKey($orderId)->update(['status' => 'cancelled']);

        $document->update(['status' => 'expired']);

        $this->postJson("/api/v1/orders/{$orderId}/reorder")
            ->assertStatus(422)
            ->assertJsonValidationErrors('payment_method');
        $this->assertSame(1, Order::count());

        $document->update(['status' => 'approved']);

        $this->postJson("/api/v1/orders/{$orderId}/reorder")->assertCreated();
    }

    public function test_status_endpoint_reports_the_lock_and_admin_approval_lifts_it(): void
    {
        $user = $this->customer();

        $this->getJson('/api/v1/documents/verification-status')
            ->assertOk()
            ->assertJsonPath('data.identity_status', 'not_submitted')
            ->assertJsonPath('data.cod_available', false);

        $document = $this->idDocument($user, 'pending');
        $this->getJson('/api/v1/documents/verification-status')
            ->assertJsonPath('data.identity_status', 'pending')
            ->assertJsonPath('data.cod_available', false);

        Sanctum::actingAs(User::factory()->create(['role' => 'admin']));
        $this->postJson("/api/v1/admin/documents/{$document->id}/approve")->assertOk();

        Sanctum::actingAs($user->fresh());
        $this->getJson('/api/v1/documents/verification-status')
            ->assertJsonPath('data.identity_status', 'verified')
            ->assertJsonPath('data.cod_available', true);
        $this->book('cash')->assertCreated();
    }

    public function test_an_expired_approved_id_can_be_replaced(): void
    {
        $this->withCustomerIdentity([]); // fakes the media disk
        $user = $this->customer();
        $this->idDocument($user, 'approved', ['expires_at' => now()->subDay()]);

        $this->post('/api/v1/documents/identity-onboarding', [
            'selfie' => UploadedFile::fake()->image('selfie.jpg'),
            'id_type' => 'passport',
            'id_number' => 'P1234567',
            'valid_id_front' => UploadedFile::fake()->image('front.jpg'),
            'valid_id_back' => UploadedFile::fake()->image('back.jpg'),
        ], ['Accept' => 'application/json'])->assertCreated();

        $this->getJson('/api/v1/documents/verification-status')
            ->assertJsonPath('data.identity_status', 'pending');
    }
}
