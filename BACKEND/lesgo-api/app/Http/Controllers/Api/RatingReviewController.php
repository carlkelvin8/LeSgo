<?php

namespace App\Http\Controllers\Api;

use App\Models\Order;
use App\Models\Partner;
use App\Models\RatingReview;
use App\Http\Controllers\Controller;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;

class RatingReviewController extends Controller
{
    /**
     * List reviews with filtering and pagination.
     */
    public function index(Request $request): JsonResponse
    {
        $validated = $request->validate([
            'driver_id' => 'nullable|integer',
            'service_id' => 'nullable|integer',
            'rating' => 'nullable|integer|min:1|max:5',
            'status' => 'nullable|in:pending,approved,rejected',
            'per_page' => 'nullable|integer|min:1|max:100',
        ]);

        $query = RatingReview::with([
            'user:id,name,profile_photo_url',
            'order:id,status,created_at',
            'driver:id,name,profile_photo_url',
            'service:id,name,code',
        ]);

        // Filter by driver
        if (!empty($validated['driver_id'])) {
            $query->where('driver_id', $validated['driver_id']);
        }

        // Filter by service
        if (!empty($validated['service_id'])) {
            $query->where('service_id', $validated['service_id']);
        }

        // Filter by rating
        if (!empty($validated['rating'])) {
            $query->where('overall_rating', $validated['rating']);
        }

        // Filter by status (admins can see all, users only see approved)
        $user = $request->user();
        if (!empty($validated['status']) && $user && $user->isAdmin()) {
            $query->where('status', $validated['status']);
        } else {
            $query->public();
        }

        $perPage = (int) ($validated['per_page'] ?? 20);
        $reviews = $query->orderByDesc('created_at')->paginate($perPage);
        $this->hideAnonymousAuthors($reviews->getCollection(), $user);

        return $this->success($reviews, 'Reviews retrieved successfully');
    }

    /**
     * List approved reviews for a partner (via completed orders).
     */
    public function partnerReviews(Request $request, Partner $partner): JsonResponse
    {
        $validated = $request->validate([
            'per_page' => 'nullable|integer|min:1|max:100',
        ]);

        $perPage = (int) ($validated['per_page'] ?? 20);

        $reviews = RatingReview::with([
            'user:id,name,profile_photo_url',
            'order:id,status,created_at,partner_id',
            'driver:id,name,profile_photo_url',
            'service:id,name,code',
        ])
            ->public()
            ->whereHas('order', function ($query) use ($partner) {
                $query->where('partner_id', $partner->id);
            })
            ->orderByDesc('created_at')
            ->paginate($perPage);
        $this->hideAnonymousAuthors($reviews->getCollection(), null);

        return $this->success($reviews, 'Partner reviews retrieved successfully');
    }

    /**
     * Create a new review.
     */
    public function store(Request $request): JsonResponse
    {
        $validated = $request->validate([
            'order_id' => 'required|integer|exists:orders,id',
            'overall_rating' => 'required|integer|min:1|max:5',
            'service_rating' => 'nullable|integer|min:1|max:5',
            'driver_rating' => 'nullable|integer|min:1|max:5',
            'delivery_time_rating' => 'nullable|integer|min:1|max:5',
            'communication_rating' => 'nullable|integer|min:1|max:5',
            'professionalism_rating' => 'nullable|integer|min:1|max:5',
            'review_title' => 'nullable|string|max:255',
            'review_comment' => 'nullable|string|max:2000',
            'review_tags' => 'nullable|array',
            'review_images' => 'nullable|array',
            'is_anonymous' => 'nullable|boolean',
            'is_public' => 'nullable|boolean',
        ]);

        $user = $request->user();

        // Check if user has already reviewed this order
        $review = \Illuminate\Support\Facades\DB::transaction(function () use ($validated, $user) {
            $order = Order::whereKey($validated['order_id'])->lockForUpdate()->firstOrFail();
            if ((int) $order->customer_id !== (int) $user->id) {
                abort(403, 'You can only review your own orders.');
            }
            if ($order->status !== 'completed') {
                abort(400, 'You can only review completed orders.');
            }
            if (RatingReview::where('order_id', $order->id)->exists()) {
                abort(409, 'You have already reviewed this order.');
            }

            // Identity, verification, and moderation state are server-owned.
            return RatingReview::create([
                ...$validated,
                'user_id' => $user->id,
                'driver_id' => $order->driver?->id,
                'service_id' => $order->service_id,
                'is_verified' => true,
                'status' => 'pending',
                'is_public' => $validated['is_public'] ?? true,
                'is_anonymous' => $validated['is_anonymous'] ?? false,
            ]);
        });

        // A new review waits for approval; the admin panel updates the rider's
        // average when it approves one.

        $review->load([
            'user:id,name,profile_photo_url',
            'driver:id,name,profile_photo_url',
            'service:id,name,code',
        ]);

        return $this->created($review, 'Review created successfully');
    }

    /**
     * Get current user's reviews.
     */
    public function myReviews(Request $request): JsonResponse
    {
        $user = $request->user();
        $perPage = (int) $request->input('per_page', 20);

        $reviews = RatingReview::where('user_id', $user->id)
            ->with([
                'order:id,status,created_at',
                'driver:id,name,profile_photo_url',
                'service:id,name,code',
            ])
            ->orderByDesc('created_at')
            ->paginate($perPage);

        return $this->success($reviews, 'My reviews retrieved successfully');
    }

    /**
     * Get review statistics.
     */
    public function statistics(Request $request): JsonResponse
    {
        $driverId = $request->input('driver_id');
        $serviceId = $request->input('service_id');
        $partnerId = $request->input('reviewable_type') === 'partner'
            ? $request->integer('reviewable_id')
            : null;

        $averages = RatingReview::getAverageRatings($driverId, $serviceId, $partnerId);
        $distribution = RatingReview::getRatingDistribution($driverId, $serviceId, $partnerId);

        return $this->success([
            'average_rating' => $averages['overall_rating'],
            'total_reviews' => $averages['total_reviews'],
            'rating_breakdown' => [
                'overall' => $averages['overall_rating'],
                'service' => $averages['service_rating'],
                'driver' => $averages['driver_rating'],
                'delivery_time' => $averages['delivery_time_rating'],
                'communication' => $averages['communication_rating'],
                'professionalism' => $averages['professionalism_rating'],
            ],
            'rating_distribution' => $distribution,
        ], 'Review statistics retrieved successfully');
    }

    /**
     * Get a specific review.
     */
    public function show(Request $request, $reviewId): JsonResponse
    {
        $review = RatingReview::with([
            'user:id,name,profile_photo_url',
            'order:id,status,created_at',
            'driver:id,name,profile_photo_url',
            'service:id,name,code',
        ])->find($reviewId);

        if (!$review) {
            return $this->error('Review not found.', 404);
        }

        // Check access permissions
        $user = $request->user();
        if (($review->status !== 'approved' || !$review->is_public) && !$user?->isAdmin()) {
            return $this->error('Review not available.', 403);
        }
        $this->hideAnonymousAuthors(collect([$review]), $user);

        return $this->success($review, 'Review retrieved successfully');
    }

    /**
     * Update a review (within 24 hours).
     */
    public function update(Request $request, $reviewId): JsonResponse
    {
        $user = $request->user();

        $review = RatingReview::where('user_id', $user->id)->find($reviewId);

        if (!$review) {
            return $this->error('Review not found.', 404);
        }

        // Check if review can be edited (within 24 hours)
        if (!$review->canBeEdited()) {
            return $this->error('Reviews can only be edited within 24 hours of creation.', 403);
        }

        $validated = $request->validate([
            'overall_rating' => 'nullable|integer|min:1|max:5',
            'service_rating' => 'nullable|integer|min:1|max:5',
            'driver_rating' => 'nullable|integer|min:1|max:5',
            'delivery_time_rating' => 'nullable|integer|min:1|max:5',
            'communication_rating' => 'nullable|integer|min:1|max:5',
            'professionalism_rating' => 'nullable|integer|min:1|max:5',
            'review_title' => 'nullable|string|max:255',
            'review_comment' => 'nullable|string|max:2000',
            'review_tags' => 'nullable|array',
            'review_images' => 'nullable|array',
            'is_anonymous' => 'nullable|boolean',
        ]);

        $review = DB::transaction(function () use ($review, $validated) {
            // An admin may be approving or rejecting it right now.
            $review = RatingReview::whereKey($review->id)->lockForUpdate()->firstOrFail();
            if (! $review->canBeEdited()) {
                return null;
            }

            $review->fill($validated);
            if (! $review->isDirty()) {
                return $review;
            }

            // What an admin approved is not what others would read now.
            $wasCounted = $review->status === 'approved';
            $review->fill(['status' => 'pending', 'moderated_at' => null, 'moderated_by' => null])->save();

            if ($wasCounted && $review->driver_id) {
                $this->updateDriverRating($review->driver_id);
            }

            return $review;
        });

        if (! $review) {
            return $this->error('This review can no longer be edited.', 403);
        }

        $review->load([
            'user:id,name,profile_photo_url',
            'driver:id,name,profile_photo_url',
            'service:id,name,code',
        ]);

        return $this->success($review, 'Review updated successfully');
    }

    /** Only admins learn who wrote an anonymous review. */
    private function hideAnonymousAuthors(\Illuminate\Support\Collection $reviews, ?\App\Models\User $viewer): void
    {
        if ($viewer?->isAdmin()) {
            return;
        }

        foreach ($reviews->where('is_anonymous', true) as $review) {
            $review->user_id = null;
            $review->order_id = null;
            $review->setRelation('user', null)->setRelation('order', null);
        }
    }

    /**
     * Update driver's average rating.
     */
    private function updateDriverRating(int $driverId): void
    {
        $driver = \App\Models\User::find($driverId);
        if ($driver && $driver->driverProfile) {
            $averages = RatingReview::getAverageRatings($driverId);
            $driver->driverProfile->update([
                'rating' => $averages['overall_rating'] ?? 0,
            ]);
        }
    }
}
