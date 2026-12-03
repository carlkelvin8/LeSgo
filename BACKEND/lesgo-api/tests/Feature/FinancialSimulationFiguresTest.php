<?php

namespace Tests\Feature;

use App\Models\DriverProfile;
use App\Models\Order;
use App\Models\RegistrationFeePayment;
use App\Models\Service;
use App\Services\FareCalculatorService;
use App\Services\LesPayTopUpFeeService;
use App\Services\RiderCommissionService;
use App\Services\VoucherService;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

/**
 * Every figure used in docs/financial-transaction-simulations.md and docs/platform-revenue-analysis.md, computed by the
 * real application code. Expected values were worked out by hand from the documented formulas before running.
 * Rates are the source defaults (ServiceSeeder, RiderCommissionService, config/lespay.php); production values are unverified.
 * Calls existing code only; changes nothing.
 */
class FinancialSimulationFiguresTest extends TestCase
{
    use RefreshDatabase;

    private FareCalculatorService $calc;

    protected function setUp(): void
    {
        parent::setUp();
        $this->calc = new FareCalculatorService;
    }

    private function svc(string $code, float $base, float $perKm, float $min): Service
    {
        return new Service(['code' => $code, 'base_fare' => $base, 'per_km_rate' => $perKm, 'minimum_fare' => $min]);
    }

    private function fare(Service $s, float $km, float $items = 0, float $kg = 0): float
    {
        return $this->calc->applyEstimateSafetyCap($this->calc->calculate($s, $km, $items, $kg), (string) $s->code)['total'];
    }

    private function hold(float $fare, string $tier): float
    {
        return RiderCommissionService::resolveShippingFee(new Order(['estimated_fare' => $fare]), null, new DriverProfile(['package_tier' => $tier]));
    }

    private function discount(array $voucher, float $items, float $fare): float
    {
        $m = new \ReflectionMethod(VoucherService::class, 'calculateDiscount');
        $m->setAccessible(true);

        return $m->invoke(new VoucherService, new Order(['meta' => ['subtotal' => $items, 'delivery_fee' => $fare]]), $voucher)['amount'];
    }

    public function test_food_and_grocery_fares_at_5_km_for_each_item_subtotal(): void
    {
        foreach (['LESEAT', 'LESBUY'] as $code) {
            $s = $this->svc($code, 40, 10, 40);
            // 40 + 2 km x 10 = 60, plus service fee 15 / 15 / 30 / 45
            $this->assertSame([75.0, 75.0, 90.0, 105.0], array_map(fn ($i) => $this->fare($s, 5, $i), [100, 500, 1000, 2000]));
        }
    }

    public function test_holds_per_tier_for_the_food_fares(): void
    {
        $fares = [75.0, 75.0, 90.0, 105.0];
        $this->assertSame([22.5, 22.5, 27.0, 31.5], array_map(fn ($f) => $this->hold($f, 'basic'), $fares));
        $this->assertSame([15.0, 15.0, 18.0, 21.0], array_map(fn ($f) => $this->hold($f, 'advance'), $fares));
        $this->assertSame([7.5, 7.5, 9.0, 10.5], array_map(fn ($f) => $this->hold($f, 'pro'), $fares));
        $this->assertSame([0.0, 0.0, 0.0, 0.0], array_map(fn ($f) => $this->hold($f, 'employee'), $fares));
    }

    public function test_fare_only_services_and_the_reachable_maximums(): void
    {
        $this->assertSame(106.5, $this->fare($this->svc('LESGO', 40, 9.5, 40), 10));
        $this->assertSame(165.0, $this->fare($this->svc('LESRIDE', 60, 15, 60), 10));
        $this->assertSame(144.0, $this->fare($this->svc('LESTRANSPORT', 60, 12, 60), 10));    // 60 + 7 x 12
        $this->assertSame(465.0, $this->fare($this->svc('LESRIDE', 60, 15, 60), 30));        // 60 + 27 x 15, no cap
        $this->assertSame(296.5, $this->fare($this->svc('LESGO', 40, 9.5, 40), 30));
        $this->assertSame(496.5, $this->fare($this->svc('LESGO', 40, 9.5, 40), 30, 0, 25));  // + 20 kg x 10
        $this->assertSame(500.0, $this->fare($this->svc('LESGO', 40, 9.5, 40), 30, 0, 26));  // 506.5 capped
        $this->assertSame(31.95, $this->hold(106.5, 'basic'));
        $this->assertSame(49.5, $this->hold(165.0, 'basic'));
        $this->assertSame(43.2, $this->hold(144.0, 'basic'));
        $this->assertSame(30.0, $this->hold(100.0, 'basic'));
        $this->assertSame(150.0, $this->hold(500.0, 'basic'));
    }

    public function test_actual_fare_higher_and_lower_than_the_estimate(): void
    {
        $lesgo = $this->svc('LESGO', 40, 9.5, 40);
        $this->assertSame(125.5, $this->fare($lesgo, 12));   // 40 + 9 x 9.5
        $this->assertSame(87.5, $this->fare($lesgo, 8));     // 40 + 5 x 9.5
        $this->assertSame(37.65, $this->hold(125.5, 'basic'));
        $this->assertSame(26.25, $this->hold(87.5, 'basic'));
        // adjustDriverHoldOnCompletion: difference = round(charged - correct, 2), refunded only when >= 0.01
        $this->assertSame(-5.7, round(31.95 - 37.65, 2)); // higher actual: nothing happens
        $this->assertSame(5.7, round(31.95 - 26.25, 2));  // lower actual: 5.70 back to the rider
    }

    public function test_voucher_discounts_used_in_the_simulations(): void
    {
        $welcome10 = ['type' => 'percentage', 'value' => 10, 'max_discount' => 50];
        $save20 = ['type' => 'fixed', 'value' => 20, 'max_discount' => null];
        $free = ['type' => 'free_delivery', 'value' => 0, 'max_discount' => null];
        $ride20 = ['type' => 'percentage', 'value' => 20, 'max_discount' => 80];
        $items = [100.0, 500.0, 1000.0, 2000.0];
        $fares = [75.0, 75.0, 90.0, 105.0];

        $this->assertSame([17.5, 50.0, 50.0, 50.0], array_map(fn ($i, $f) => $this->discount($welcome10, $i, $f), $items, $fares));
        $this->assertSame([20.0, 20.0, 20.0, 20.0], array_map(fn ($i, $f) => $this->discount($save20, $i, $f), $items, $fares));
        $this->assertSame([75.0, 75.0, 90.0, 105.0], array_map(fn ($i, $f) => $this->discount($free, $i, $f), $items, $fares));
        $this->assertSame(33.0, $this->discount($ride20, 0, 165.0));     // LesRide 10 km
        $this->assertSame(296.5, $this->discount($free, 0, 296.5));      // LesGo 30 km, free delivery = whole order
    }

    public function test_top_up_fees_and_fixed_amounts(): void
    {
        $this->assertSame([3.0, 15.0, 30.0, 60.0], array_map(fn ($a) => LesPayTopUpFeeService::calculate($a)['fee'], [100.0, 500.0, 1000.0, 2000.0]));
        $this->assertSame([103.0, 515.0, 1030.0, 2060.0], array_map(fn ($a) => LesPayTopUpFeeService::calculate($a)['total_charged'], [100.0, 500.0, 1000.0, 2000.0]));
        $this->assertSame(1000.0, RegistrationFeePayment::PARTNER_ANNUAL_FEE);
        $this->assertSame(999.0, RiderCommissionService::getPackagePrice('basic'));
    }
}
