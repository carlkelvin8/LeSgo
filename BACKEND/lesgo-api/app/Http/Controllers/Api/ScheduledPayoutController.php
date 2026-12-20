<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\ScheduledPayout;
use App\Models\WalletLinkedAccount;
use Carbon\CarbonImmutable;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Illuminate\Validation\ValidationException;

class ScheduledPayoutController extends Controller
{
    public function show(Request $request): JsonResponse
    {
        abort_unless($request->user()->isDriver(), 403);
        $schedule = ScheduledPayout::where('user_id', $request->user()->id)->first();

        return $this->success($this->data($schedule));
    }

    public function update(Request $request): JsonResponse
    {
        abort_unless($request->user()->isDriver(), 403);
        $data = $request->validate([
            'enabled' => 'required|boolean',
            'frequency' => 'required|in:daily,weekly,monthly',
            'weekly_day' => 'required|integer|between:1,7',
            'monthly_day' => 'required|integer|between:1,28',
            'time' => 'required|date_format:H:i',
            'threshold' => 'required|numeric|min:10|max:100000|decimal:0,2',
            'account_provider' => 'nullable|in:gcash,maya',
        ]);
        // A rider may always turn off future payouts, even after registration expires.
        if ($request->boolean('enabled')) {
            abort_unless(\App\Services\RegistrationFeeService::canAccessOperationalFeatures($request->user()), 403, 'An active rider account is required to enable automatic payouts.');
        }
        if ($request->boolean('enabled') && (! ($data['account_provider'] ?? null)
            || ! WalletLinkedAccount::where('user_id', $request->user()->id)
                ->where('provider', $data['account_provider'])->exists())) {
            throw ValidationException::withMessages(['account_provider' => 'Link your selected GCash or Maya account before enabling automatic payouts.']);
        }

        $schedule = DB::transaction(function () use ($request, $data) {
            // Lock the existing user row too: concurrent first saves must not create two schedules.
            $request->user()->newQuery()->whereKey($request->user()->id)->lockForUpdate()->firstOrFail();
            $schedule = ScheduledPayout::where('user_id', $request->user()->id)->lockForUpdate()->first()
                ?? new ScheduledPayout(['user_id' => $request->user()->id]);
            $schedule->fill($data);
            $schedule->next_run_at = $schedule->enabled ? $schedule->nextOccurrence(CarbonImmutable::now()) : null;
            $schedule->save();

            return $schedule;
        });

        return $this->success($this->data($schedule), 'Scheduled payout settings saved');
    }

    private function data(?ScheduledPayout $schedule): array
    {
        return [
            'enabled' => $schedule?->enabled ?? false,
            'frequency' => $schedule?->frequency ?? 'weekly',
            'weekly_day' => $schedule?->weekly_day ?? 1,
            'monthly_day' => $schedule?->monthly_day ?? 1,
            'time' => $schedule?->time ?? '09:00',
            'threshold' => $schedule?->threshold ?? '500.00',
            'account_provider' => $schedule?->account_provider,
            'timezone' => ScheduledPayout::TIMEZONE,
            'next_run_at' => $schedule?->next_run_at?->toIso8601String(),
            'last_run_at' => $schedule?->last_run_at?->toIso8601String(),
            'last_result' => $schedule?->last_result,
        ];
    }
}
