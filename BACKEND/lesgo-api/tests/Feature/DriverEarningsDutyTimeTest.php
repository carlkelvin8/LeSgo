<?php

namespace Tests\Feature;

use App\Models\DriverDutyAttendance;
use App\Models\DriverProfile;
use App\Models\Order;
use App\Models\User;
use App\Services\DriverDutyTimeService;
use App\Services\DriverEarningsService;
use Illuminate\Support\Facades\DB;
use Tests\TestCase;

class DriverEarningsDutyTimeTest extends TestCase
{
    public function test_today_uses_manila_midnight_and_preserves_zero_recorded_earnings(): void
    {
        $this->travelTo(now()->setDate(2026, 10, 16)->setTime(8, 0));
        $user = User::factory()->driver()->create();
        $profile = DriverProfile::factory()->create(['user_id' => $user->id]);
        Order::factory()->completed()->create([
            'driver_id' => $profile->id, 'completed_at' => '2026-10-15 16:00:00', 'driver_share' => 0,
            'estimated_fare' => 999,
        ]);
        Order::factory()->completed()->create([
            'driver_id' => $profile->id, 'completed_at' => '2026-10-15 15:59:59', 'driver_share' => 100,
        ]);
        $summary = app(DriverEarningsService::class)->getEarnings($user, 'today')['summary'];
        $this->assertEquals(1, $summary['completed_trips']);
        $this->assertEquals(0, $summary['total_earnings']);
    }

    public function test_rolling_range_includes_previous_month_and_manila_boundary(): void
    {
        $this->travelTo(now()->setDate(2026, 10, 16)->setTime(8, 0));
        $user = User::factory()->driver()->create();
        $profile = DriverProfile::factory()->create(['user_id' => $user->id]);
        foreach (['2026-09-16 15:59:59', '2026-09-16 16:00:00', '2026-10-16 07:00:00'] as $date) {
            Order::factory()->completed()->create([
                'driver_id' => $profile->id, 'completed_at' => $date, 'driver_share' => 100,
            ]);
        }
        $data = app(DriverEarningsService::class)->getEarnings($user, 'last30days');
        $this->assertEquals(2, $data['summary']['completed_trips']);
        $this->assertEquals(200, $data['summary']['total_earnings']);
        $this->assertEquals(0, $data['summary']['duty_hours']);
        $this->assertNull($data['summary']['average_per_duty_hour']);
    }

    public function test_duty_patch_records_one_session_and_closes_it(): void
    {
        // Mid-morning Manila time, so the two hours this test travels never
        // cross the Philippine midnight that the attendance check uses.
        $this->travelTo(now('Asia/Manila')->setDate(2026, 10, 16)->setTime(10, 0)->setTimezone(config('app.timezone')));
        $user = User::factory()->driver()->create();
        $profile = DriverProfile::factory()->create(['user_id' => $user->id]);
        // Going on duty requires today's attendance photo.
        DriverDutyAttendance::create([
            'driver_profile_id' => $profile->id,
            'user_id' => $user->id,
            'photo_path' => 'attendance/test.jpg',
            'on_duty' => true,
            'captured_at' => now(),
        ]);
        $this->activatePartner($user);
        $this->actingAs($user, 'sanctum');
        $url = '/api/v1/drivers/'.$profile->id;
        $this->patchJson($url, ['is_available' => true])->assertOk();
        $this->travel(30)->minutes();
        $this->patchJson($url, ['is_available' => true])->assertOk();
        $this->assertDatabaseCount('driver_duty_sessions', 1);
        $this->travel(90)->minutes();
        Order::factory()->completed()->create(['driver_id' => $profile->id, 'driver_share' => 200]);
        Order::factory()->completed()->create([
            'driver_id' => $profile->id, 'driver_share' => 900, 'completed_at' => now()->subDays(2),
        ]);
        $this->patchJson($url, ['is_available' => false])->assertOk();
        $hours = app(DriverDutyTimeService::class)->hours($profile->id, null, null);
        $this->assertEqualsWithDelta(2, $hours, .001);
        $this->assertNotNull(DB::table('driver_duty_sessions')->first()->ended_at);
        $summary = app(DriverEarningsService::class)->getEarnings($user, 'last30days')['summary'];
        $this->assertEquals(1100, $summary['total_earnings']);
        $this->assertEquals(100, $summary['average_per_duty_hour']);
    }

    public function test_hours_clip_to_range_include_open_session_and_exclude_other_driver(): void
    {
        $this->travelTo(now()->setDate(2026, 10, 16)->setTime(12, 0));
        $profile = DriverProfile::factory()->create();
        $other = DriverProfile::factory()->create();
        DB::table('driver_duty_sessions')->insert([
            ['driver_profile_id' => $profile->id, 'started_at' => now()->subHours(5), 'ended_at' => now()->subHours(2)],
            ['driver_profile_id' => $profile->id, 'started_at' => now()->subHour(), 'ended_at' => null],
            ['driver_profile_id' => $other->id, 'started_at' => now()->subHours(5), 'ended_at' => null],
        ]);
        $this->assertEquals(2, app(DriverDutyTimeService::class)->hours($profile->id, now()->subHours(3), now()->addDay()));
    }
}
