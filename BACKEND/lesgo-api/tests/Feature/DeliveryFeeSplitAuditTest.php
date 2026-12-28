<?php

namespace Tests\Feature;

use App\Models\DriverProfile;
use App\Models\Order;
use App\Services\RiderCommissionService;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

/**
 * Consistency checks for the delivery-fee split and rider packages. They pin no new rule: the split amounts themselves
 * are asserted in ComputationReferenceTest and OrderRulesRegressionTest. These catch places that drift apart.
 * The rider-app checks need the monorepo and are skipped in the standalone Lesgo-API repository.
 */
class DeliveryFeeSplitAuditTest extends TestCase
{
    use RefreshDatabase;

    public function test_shares_and_hold_reconcile_with_the_fare_to_within_one_centavo(): void
    {
        // Each figure is rounded on its own, so 40.45 on Basic records 28.32 + 12.14 = 40.46 today.
        // One centavo is the current behaviour, not a target; more than that is a defect.
        foreach (array_keys(RiderCommissionService::getConfiguredRates()) as $tier) {
            $profile = new DriverProfile(['package_tier' => $tier]);
            for ($centavos = 4000; $centavos <= 50000; $centavos += 245) {
                $fare = $centavos / 100;
                $order = new Order(['estimated_fare' => $fare]);
                RiderCommissionService::applySharesToOrder($order, $profile);
                $hold = RiderCommissionService::resolveShippingFee($order, null, $profile);

                $gap = abs($this->centavos($order->driver_share) + $this->centavos($order->platform_share) - $centavos);
                $this->assertLessThanOrEqual(1, $gap, "{$tier} shares of {$fare}");
                $holdGap = abs($this->centavos($hold) - $this->centavos($order->platform_share));
                $this->assertLessThanOrEqual(1, $holdGap, "{$tier} hold vs LeSgo share of {$fare}");
            }
        }
    }

    public function test_package_labels_state_the_default_rates(): void
    {
        foreach ($this->paidPackages() as $package) {
            $this->assertStringStartsWith($this->splitText($package).' profit share', $package['profit_share_label']);
        }
    }

    public function test_rider_app_constants_match_the_server_defaults(): void
    {
        $dart = $this->monorepoFile('RIDERSIDE/lib/core/utils/rider_commission_utils.dart');

        foreach ($this->paidPackages() as $package) {
            $tier = $package['tier'];
            $this->assertSame($package['commission_rate'], $this->number("/{$tier}Rate = ([\d.]+);/", $dart), "{$tier} rate");
            $this->assertSame($package['one_time_price'], $this->number("/{$tier}OneTimePrice = ([\d.]+);/", $dart), "{$tier} price");
        }
    }

    public function test_rider_terms_state_the_server_default_prices_and_splits(): void
    {
        $terms = $this->monorepoFile('RIDERSIDE/lib/core/constants/affiliate_terms.dart');

        foreach ($this->paidPackages() as $package) {
            $label = $package['label'];
            $this->assertSame($package['one_time_price'], $this->number("/^{$label} — Php ([\d.]+) /mu", $terms), "{$label} price");
            $this->assertMatchesRegularExpression(
                "/^{$label} — Php [\d.]+ \(Platform Use with ".preg_quote($this->splitText($package), '/').' Setup/mu',
                $terms,
            );
        }
    }

    /** @return list<array<string, mixed>> */
    private function paidPackages(): array
    {
        $packages = array_values(array_filter(
            RiderCommissionService::packageCatalog(),
            fn (array $package): bool => $package['one_time_price'] !== null,
        ));
        $this->assertNotEmpty($packages);

        return $packages;
    }

    /** "70/30" for a rider rate of 0.70. */
    private function splitText(array $package): string
    {
        $rider = (int) round($package['commission_rate'] * 100);

        return $rider.'/'.(100 - $rider);
    }

    private function centavos(mixed $amount): int
    {
        return (int) round((float) $amount * 100);
    }

    private function number(string $pattern, string $text): float
    {
        $this->assertSame(1, preg_match($pattern, $text, $match), "Not found: {$pattern}");

        return (float) $match[1];
    }

    private function monorepoFile(string $path): string
    {
        $root = dirname(base_path(), 2);
        if (! is_dir($root.'/RIDERSIDE')) {
            $this->markTestSkipped('Needs the LEZGO monorepo (RIDERSIDE is not next to BACKEND).');
        }
        $this->assertFileExists("{$root}/{$path}");

        return file_get_contents("{$root}/{$path}");
    }
}
