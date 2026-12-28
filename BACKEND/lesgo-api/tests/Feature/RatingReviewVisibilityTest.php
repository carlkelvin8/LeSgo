<?php

namespace Tests\Feature;

use App\Models\DriverProfile;
use App\Models\Order;
use App\Models\Partner;
use App\Models\RatingReview;
use App\Models\User;
use App\Services\DriverAssignmentService;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

class RatingReviewVisibilityTest extends TestCase
{
    use RefreshDatabase;

    private function review(array $attributes = [], array $order = []): RatingReview
    {
        $order = Order::factory()->completed()->create($order);

        return RatingReview::create([
            'user_id' => $order->customer_id,
            'order_id' => $order->id,
            'driver_id' => $order->driver?->id,
            'overall_rating' => 4,
            'status' => 'approved',
            'is_public' => true,
            'is_anonymous' => false,
            ...$attributes,
        ]);
    }

    public function test_store_reviews_never_show_the_reviewers_email(): void
    {
        $partner = Partner::factory()->create();
        $review = $this->review(order: ['partner_id' => $partner->id]);

        $response = $this->getJson("/api/v1/partners/{$partner->id}/reviews")->assertOk();

        $response->assertJsonPath('data.0.user.name', $review->user->name);
        $this->assertStringNotContainsString($review->user->email, $response->getContent());
    }

    public function test_an_anonymous_review_hides_who_wrote_it_everywhere(): void
    {
        $partner = Partner::factory()->create();
        $review = $this->review(['is_anonymous' => true], ['partner_id' => $partner->id]);
        $this->actingAs(User::factory()->create(), 'sanctum');

        foreach (["/api/v1/partners/{$partner->id}/reviews", '/api/v1/reviews', "/api/v1/reviews/{$review->id}"] as $url) {
            $data = $this->getJson($url)->assertOk()->json('data');
            $shown = $data[0] ?? $data;

            $this->assertSame($review->id, $shown['id'], $url);
            $this->assertNull($shown['user'], $url);
            $this->assertNull($shown['user_id'], $url);
        }
    }

    public function test_a_private_review_is_not_listed_or_shown_to_others(): void
    {
        $partner = Partner::factory()->create();
        $review = $this->review(['is_public' => false], ['partner_id' => $partner->id]);
        $this->actingAs(User::factory()->create(), 'sanctum');

        $this->getJson("/api/v1/partners/{$partner->id}/reviews")->assertOk()->assertJsonCount(0, 'data');
        $this->getJson('/api/v1/reviews')->assertOk()->assertJsonCount(0, 'data');
        $this->getJson("/api/v1/reviews/{$review->id}")->assertForbidden();
    }

    public function test_a_review_waiting_for_approval_does_not_change_the_riders_rating(): void
    {
        $rider = DriverProfile::factory()->create(['rating' => 4.7]);
        $order = Order::factory()->completed()->create(['driver_id' => $rider->id]);

        $this->actingAs($order->customer, 'sanctum')
            ->postJson('/api/v1/reviews', ['order_id' => $order->id, 'overall_rating' => 1])
            ->assertCreated();

        $this->assertSame(4.7, $rider->fresh()->rating);
    }

    public function test_the_customer_can_see_whether_the_order_was_rated(): void
    {
        $order = Order::factory()->completed()->create();
        $this->actingAs($order->customer, 'sanctum');

        $this->getJson("/api/v1/orders/{$order->id}")->assertOk()->assertJsonPath('data.reviews_exists', false);
        $this->postJson('/api/v1/reviews', ['order_id' => $order->id, 'overall_rating' => 5])->assertCreated();
        $this->getJson("/api/v1/orders/{$order->id}")->assertOk()->assertJsonPath('data.reviews_exists', true);
    }

    public function test_a_rider_without_ratings_is_not_ranked_as_the_worst(): void
    {
        $order = Order::factory()->create(['pickup_lat' => 14.6, 'pickup_lng' => 120.98]);
        $new = DriverProfile::factory()->create(['rating' => 0])->user;
        $poor = DriverProfile::factory()->create(['rating' => 1.5])->user;

        $rank = new \ReflectionMethod(DriverAssignmentService::class, 'rankDriversByScore');
        $ranked = $rank->invoke(app(DriverAssignmentService::class), $order, collect([$poor, $new]));

        $this->assertSame($new->id, $ranked->first()->id);
    }

    public function test_changing_an_approved_review_sends_it_back_for_approval(): void
    {
        $rider = DriverProfile::factory()->create(['rating' => 4.0]);
        $admin = User::factory()->create(['role' => 'admin']);
        $this->review(['overall_rating' => 5], ['driver_id' => $rider->id]);
        $review = $this->review(
            ['overall_rating' => 3, 'moderated_at' => now(), 'moderated_by' => $admin->id],
            ['driver_id' => $rider->id],
        );

        $this->actingAs($review->user, 'sanctum')
            ->putJson("/api/v1/reviews/{$review->id}", ['review_comment' => 'Changed after approval'])
            ->assertOk()->assertJsonPath('data.status', 'pending');

        $review->refresh();
        $this->assertNull($review->moderated_at);
        $this->assertNull($review->moderated_by);
        $this->assertSame(5.0, (float) $rider->fresh()->rating);
        $this->actingAs(User::factory()->create(), 'sanctum')
            ->getJson("/api/v1/reviews/{$review->id}")->assertForbidden();
    }

    public function test_a_review_waiting_for_approval_can_still_be_corrected(): void
    {
        $rider = DriverProfile::factory()->create(['rating' => 4.7]);
        $review = $this->review(['status' => 'pending'], ['driver_id' => $rider->id]);

        $this->actingAs($review->user, 'sanctum')
            ->putJson("/api/v1/reviews/{$review->id}", ['overall_rating' => 1])->assertOk();

        $this->assertSame('pending', $review->fresh()->status);
        $this->assertSame(4.7, (float) $rider->fresh()->rating);
    }

    public function test_saving_a_review_unchanged_keeps_its_approval(): void
    {
        $review = $this->review(['review_comment' => 'Good', 'overall_rating' => 4]);

        $this->actingAs($review->user, 'sanctum')
            ->putJson("/api/v1/reviews/{$review->id}", ['overall_rating' => 4, 'review_comment' => 'Good'])->assertOk();

        $this->assertSame('approved', $review->fresh()->status);
    }

    public function test_a_rejected_review_cannot_be_changed(): void
    {
        $review = $this->review(['status' => 'rejected']);

        $this->actingAs($review->user, 'sanctum')
            ->putJson("/api/v1/reviews/{$review->id}", ['review_comment' => 'Again'])->assertForbidden();
    }
}
