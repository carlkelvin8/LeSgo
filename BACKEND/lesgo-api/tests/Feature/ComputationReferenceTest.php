<?php

namespace Tests\Feature;

use App\Models\DriverProfile;
use App\Models\Order;
use App\Models\Service;
use App\Services\FareCalculatorService;
use App\Services\LesPayTopUpFeeService;
use App\Services\RiderCommissionService;
use App\Services\VoucherService;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

/**
 * Characterisation tests for docs/computation-reference.md. Every expected value below was worked out by hand
 * from the formula quoted in that document BEFORE running the code; none is copied from program output.
 * They only call existing code and never change it. Service rates mirror database/seeders/ServiceSeeder.php.
 */
class ComputationReferenceTest extends TestCase
{
    use RefreshDatabase;

    private function service(string $code, ?float $base, ?float $perKm, ?float $min): Service
    {
        return new Service(['code' => $code, 'base_fare' => $base, 'per_km_rate' => $perKm, 'minimum_fare' => $min]);
    }

    public function test_lesgo_fare_by_hand(): void
    {
        $calc = new FareCalculatorService;
        $lesgo = $this->service('LESGO', 40, 9.5, 40);

        // 10 km: (10 - 3) * 9.5 = 66.5; 40 + 66.5 = 106.5
        $this->assertSame(106.5, $calc->calculate($lesgo, 10)['total']);
        // 40 km is clamped to 30 km: 27 * 9.5 = 256.5; 40 + 256.5 = 296.5
        $this->assertSame(296.5, $calc->calculate($lesgo, 40)['total']);
        // 5 km, 8 kg: distance 2 * 9.5 = 19; weight (8 - 5) * 10 = 30; 40 + 19 + 30 = 89
        $this->assertSame(89.0, $calc->calculate($lesgo, 5, 0, 8)['total']);
        // exactly 5 kg is not surcharged
        $this->assertSame(0.0, $calc->calculate($lesgo, 5, 0, 5)['weight_surcharge']);
    }

    public function test_leseat_service_fee_tiers_by_hand(): void
    {
        $calc = new FareCalculatorService;
        $eat = $this->service('LESEAT', 40, 10, 40);

        $this->assertSame(15.0, $calc->calculate($eat, 3, 500)['service_fee']);
        $this->assertSame(30.0, $calc->calculate($eat, 3, 500.01)['service_fee']);
        $this->assertSame(30.0, $calc->calculate($eat, 3, 1000)['service_fee']);
        $this->assertSame(45.0, $calc->calculate($eat, 3, 1000.01)['service_fee']);
        // 10 km, order value 600: 40 + 7 * 10 + 30 = 140
        $this->assertSame(140.0, $calc->calculate($eat, 10, 600)['total']);
        // LESRIDE never pays a service fee or weight surcharge: 60 + 7 * 15 = 165
        $ride = $this->service('LESRIDE', 60, 15, 60);
        $this->assertSame(165.0, $calc->calculate($ride, 10, 5000, 50)['total']);
    }

    public function test_hardcoded_fallbacks_when_the_service_row_has_no_rates(): void
    {
        $calc = new FareCalculatorService;

        $lesgo = $calc->calculate($this->service('LESGO', null, null, null), 5);
        $this->assertSame(40.0, $lesgo['base_fare']);
        $this->assertSame(19.0, $lesgo['distance_fare']); // 2 km * 9.5 fallback for LESGO
        $other = $calc->calculate($this->service('LESBUY', null, null, null), 5);
        $this->assertSame(20.0, $other['distance_fare']); // 2 km * 10.0 fallback for every other code
    }

    public function test_estimate_safety_cap_applies_to_everything_except_lesride(): void
    {
        $calc = new FareCalculatorService;

        $this->assertSame(500.0, $calc->applyEstimateSafetyCap(['total' => 700.0], 'lesgo')['total']);
        $this->assertSame(296.5, $calc->applyEstimateSafetyCap(['total' => 296.5], 'LESGO')['total']);
        $this->assertSame(700.0, $calc->applyEstimateSafetyCap(['total' => 700.0], 'LESRIDE')['total']);
    }

    public function test_rider_and_platform_share_per_tier_and_rounding(): void
    {
        $split = function (string $tier, float $fare): array {
            $order = new Order(['estimated_fare' => $fare]);
            RiderCommissionService::applySharesToOrder($order, new DriverProfile(['package_tier' => $tier]));

            return [(float) $order->driver_share, (float) $order->platform_share];
        };

        $this->assertSame([70.0, 30.0], $split('basic', 100.0));
        $this->assertSame([80.0, 20.0], $split('advance', 100.0));
        $this->assertSame([90.0, 10.0], $split('pro', 100.0));
        $this->assertSame([100.0, 0.0], $split('employee', 100.0));
        // 33.33 basic: rider 33.33 * 0.7 = 23.331 -> 23.33; platform 33.33 - 23.331 = 9.999 -> 10.0
        $this->assertSame([23.33, 10.0], $split('basic', 33.33));
    }

    public function test_driver_hold_is_the_platform_share_and_zero_for_employees(): void
    {
        $order = new Order(['estimated_fare' => 100]);
        $this->assertSame(30.0, RiderCommissionService::resolveShippingFee($order));
        $this->assertSame(20.0, RiderCommissionService::resolveShippingFee($order, null, new DriverProfile(['package_tier' => 'advance'])));
        $this->assertSame(10.0, RiderCommissionService::resolveShippingFee($order, null, new DriverProfile(['package_tier' => 'pro'])));
        $this->assertSame(0.0, RiderCommissionService::resolveShippingFee($order, null, new DriverProfile(['package_tier' => 'employee'])));
        // an explicit fare overrides the stored estimate
        $this->assertSame(60.0, RiderCommissionService::resolveShippingFee($order, 200.0));
        // a negative fare cannot produce a negative hold
        $this->assertSame(0.0, RiderCommissionService::resolveShippingFee(new Order(['estimated_fare' => -50])));
    }

    public function test_tier_aliases_and_default_prices(): void
    {
        foreach (['advanced', 'premium', 'ADVANCE'] as $alias) {
            $this->assertSame('advance', RiderCommissionService::normalizeTier($alias));
        }
        foreach (['elite', 'professional', 'pro_rider'] as $alias) {
            $this->assertSame('pro', RiderCommissionService::normalizeTier($alias));
        }
        $this->assertSame('basic', RiderCommissionService::normalizeTier('anything-else'));
        $this->assertSame(['basic' => 999.0, 'advance' => 1999.0, 'pro' => 2999.0], RiderCommissionService::getPackagePrices());
    }

    public function test_lespay_top_up_fee_is_three_percent_on_top_with_cent_rounding(): void
    {
        $this->assertSame(
            ['wallet_amount' => 100.0, 'fee' => 3.0, 'total_charged' => 103.0, 'fee_rate' => 0.03],
            LesPayTopUpFeeService::calculate(100.0)
        );
        $this->assertSame(1.0, LesPayTopUpFeeService::calculate(33.33)['fee']);
        $this->assertSame(34.33, LesPayTopUpFeeService::calculate(33.33)['total_charged']);
        $this->assertSame(0.3, LesPayTopUpFeeService::calculate(10.0)['fee']);
    }

    public function test_voucher_discount_is_capped_and_never_exceeds_the_base(): void
    {
        $service = new VoucherService;
        $discount = function (array $voucher, array $meta) use ($service): float {
            $m = new \ReflectionMethod($service, 'calculateDiscount');
            $m->setAccessible(true);

            return $m->invoke($service, new Order(['meta' => $meta]), $voucher)['amount'];
        };
        $meta = ['subtotal' => 200, 'delivery_fee' => 50]; // base = 250

        $this->assertSame(20.0, $discount(['type' => 'percentage', 'value' => 10, 'max_discount' => 20], $meta));
        $this->assertSame(25.0, $discount(['type' => 'percentage', 'value' => 10, 'max_discount' => null], $meta));
        $this->assertSame(50.0, $discount(['type' => 'fixed', 'value' => 50, 'max_discount' => null], $meta));
        $this->assertSame(30.0, $discount(['type' => 'fixed', 'value' => 50, 'max_discount' => null], ['subtotal' => 10, 'delivery_fee' => 20]));
        $this->assertSame(0.0, $discount(['type' => 'unknown', 'value' => 50, 'max_discount' => null], $meta));
    }
}
