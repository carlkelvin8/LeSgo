<?php

namespace Tests\Feature;

use App\Models\DriverProfile;
use App\Models\Order;
use App\Models\RatingReview;
use App\Models\User;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

class ReviewModerationRatingTest extends TestCase
{
    use RefreshDatabase;

    private DriverProfile $rider;

    protected function setUp(): void
    {
        parent::setUp();
        $this->actingAs(User::factory()->create(['role' => 'admin', 'admin_role' => 'super_admin', 'is_active' => true]));
        $this->rider = DriverProfile::factory()->create();
    }

    private function review(int $stars, string $status): RatingReview
    {
        $order = Order::factory()->create(['driver_id' => $this->rider->id, 'status' => 'completed']);

        return RatingReview::create([
            'user_id' => $order->customer_id,
            'order_id' => $order->id,
            'driver_id' => $this->rider->user_id,
            'overall_rating' => $stars,
            'status' => $status,
        ]);
    }

    private function moderate(RatingReview $review, string $status): void
    {
        $this->patch(route('admin.ratings.update', $review), ['status' => $status, 'is_public' => 1])
            ->assertSessionHas('success');
    }

    public function test_approving_a_review_updates_the_riders_rating(): void
    {
        $this->review(5, 'approved');

        $this->moderate($this->review(2, 'pending'), 'approved');

        $this->assertEquals(3.5, $this->rider->fresh()->rating);
    }

    public function test_rejecting_an_approved_review_takes_it_out_of_the_rating(): void
    {
        $this->review(5, 'approved');

        $this->moderate($this->review(1, 'approved'), 'rejected');

        $this->assertEquals(5, $this->rider->fresh()->rating);
    }

    public function test_rejecting_a_new_review_leaves_a_rider_without_reviews_alone(): void
    {
        $this->rider->update(['rating' => 4.7]);

        $this->moderate($this->review(1, 'pending'), 'rejected');

        $this->assertEquals(4.7, $this->rider->fresh()->rating);
    }
}
