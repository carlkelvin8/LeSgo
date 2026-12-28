<?php

namespace App\Http\Controllers\Admin;

use App\Http\Controllers\Controller;
use App\Models\DriverProfile;
use App\Models\RatingReview;
use App\Traits\SearchEscaping;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;

class RatingReviewController extends Controller
{
    use SearchEscaping;

    public function index(Request $request)
    {
        $query = RatingReview::with(['user', 'order']);

        if ($request->filled('search')) {
            $search = $this->escapeLikePattern($request->search);
            $query->whereHas('user', function ($q) use ($search) {
                $q->whereRaw($this->searchLikeSql('name'), ["%{$search}%"]);
            });
        }

        if ($request->filled('status')) {
            $query->where('status', $request->status);
        }

        if ($request->filled('min_rating')) {
            $query->where('overall_rating', '>=', $request->min_rating);
        }

        if ($request->filled('max_rating')) {
            $query->where('overall_rating', '<=', $request->max_rating);
        }

        $reviews = $query->latest()->orderByDesc('id')->paginate(20)->withQueryString();

        return view('admin.ratings.index', compact('reviews'));
    }

    public function show(RatingReview $review)
    {
        $review->load(['user', 'order', 'moderator']);

        return view('admin.ratings.show', compact('review'));
    }

    public function update(Request $request, RatingReview $review)
    {
        $validated = $request->validate([
            'status' => 'required|in:pending,approved,rejected,flagged',
            'moderation_notes' => 'nullable|string',
            'business_response' => 'nullable|string',
            'is_featured' => 'boolean',
            'is_public' => 'boolean',
        ]);

        $validated['moderated_at'] = now();
        $validated['moderated_by'] = auth()->id();
        $validated['is_featured'] = $request->boolean('is_featured');
        $validated['is_public'] = $request->boolean('is_public');
        if (filled($validated['business_response'] ?? null) && ! $review->business_responded_at) {
            $validated['business_responded_at'] = now();
        }

        DB::transaction(function () use ($review, $validated) {
            $wasCounted = $review->status === 'approved';
            $review->update($validated);

            if ($review->driver_id && ($wasCounted || $review->status === 'approved')) {
                $this->updateRiderRating((int) $review->driver_id);
            }
        });

        return redirect()->route('admin.ratings.show', $review)
            ->with('success', 'Review updated successfully.');
    }

    /** The rider's rating is the average of approved reviews; 0 means none yet. */
    private function updateRiderRating(int $riderUserId): void
    {
        $rider = DriverProfile::where('user_id', $riderUserId)->lockForUpdate()->first();

        $rider?->update([
            'rating' => round((float) RatingReview::where('driver_id', $riderUserId)
                ->where('status', 'approved')
                ->avg('overall_rating'), 2),
        ]);
    }
}
