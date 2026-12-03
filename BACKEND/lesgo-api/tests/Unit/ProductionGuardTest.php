<?php

namespace Tests\Unit;

use App\Providers\AppServiceProvider;
use App\Support\ProductionGuard;
use ReflectionMethod;
use ReflectionProperty;
use RuntimeException;
use Tests\TestCase;

class ProductionGuardTest extends TestCase
{
    public function test_safe_configuration_has_no_problems(): void
    {
        config([
            'app.debug' => false,
            'app.key' => 'base64:'.base64_encode(random_bytes(32)),
            'app.url' => 'https://api.example.com',
            'cors.allowed_origins' => ['https://admin.example.com'],
            'services.otp.allow_local_fallback' => false,
        ]);

        // The suite runs on either in-memory SQLite or the PostgreSQL CI/test database (switching the
        // driver here would open a real connection). Only the SQLite check may remain, and only on SQLite.
        $problems = ProductionGuard::problems();
        if (config('database.default') === 'sqlite') {
            $this->assertCount(1, $problems);
            $this->assertStringContainsString('sqlite', $problems[0]);
        } else {
            $this->assertSame([], $problems);
        }
    }

    public function test_every_unsafe_setting_is_reported_without_leaking_values(): void
    {
        config([
            'app.debug' => true,
            'app.key' => '',
            'app.url' => 'http://insecure.example.com',
            'cors.allowed_origins' => ['*'],
            'services.otp.allow_local_fallback' => true,
            'app.seed_test_accounts' => true,
        ]);

        $problems = ProductionGuard::problems();

        // Six configured problems, plus the SQLite one when the suite itself runs on SQLite.
        $this->assertCount(config('database.default') === 'sqlite' ? 7 : 6, $problems);
        $this->assertStringNotContainsString('insecure.example.com', implode(' ', $problems));
    }

    /**
     * Goes through the real AppServiceProvider call site, not just the helper: in production,
     * serving HTTP with an unsafe configuration must refuse to boot.
     */
    public function test_provider_refuses_to_serve_http_with_unsafe_production_config(): void
    {
        $this->app['env'] = 'production';
        $inConsole = new ReflectionProperty($this->app, 'isRunningInConsole');
        $inConsole->setAccessible(true);
        $inConsole->setValue($this->app, false);

        config([
            'app.debug' => true,
            'app.key' => 'base64:'.base64_encode(random_bytes(32)),
            'app.url' => 'https://api.example.com',
            'cors.allowed_origins' => [],
            'services.otp.allow_local_fallback' => false,
        ]);

        $provider = new AppServiceProvider($this->app);
        $guard = new ReflectionMethod($provider, 'guardProductionConfiguration');
        $guard->setAccessible(true);

        $this->expectException(RuntimeException::class);
        $this->expectExceptionMessage('APP_DEBUG');
        $guard->invoke($provider);
    }

    /**
     * SEED_TEST_ACCOUNTS only matters when a seeder runs (and the seeder refuses in production), so it
     * must not take every HTTP request down: the deployed branch's cloud.yml sets it to "true".
     * It is still reported by the deploy preflight.
     */
    public function test_seed_flag_alone_does_not_stop_http_but_is_still_reported_by_preflight(): void
    {
        $this->app['env'] = 'production';
        $inConsole = new ReflectionProperty($this->app, 'isRunningInConsole');
        $inConsole->setAccessible(true);
        $inConsole->setValue($this->app, false);

        config([
            'app.debug' => false,
            'app.key' => 'base64:'.base64_encode(random_bytes(32)),
            'app.url' => 'https://api.example.com',
            'cors.allowed_origins' => [],
            'services.otp.allow_local_fallback' => false,
            'app.seed_test_accounts' => true,
        ]);

        // The suite may itself run on SQLite, which the guard (rightly) rejects; pretend PostgreSQL
        // only for the guard call and always restore it so teardown rolls back the real connection.
        $connection = config('database.default');
        config(['database.default' => 'pgsql']);
        try {
            $provider = new AppServiceProvider($this->app);
            $guard = new ReflectionMethod($provider, 'guardProductionConfiguration');
            $guard->setAccessible(true);
            $guard->invoke($provider); // must not throw

            $blocking = ProductionGuard::requestBlockingProblems();
            $all = ProductionGuard::problems();
        } finally {
            config(['database.default' => $connection]);
        }

        $this->assertSame([], $blocking);
        $this->assertStringContainsString('SEED_TEST_ACCOUNTS', implode(' ', $all));
    }

    public function test_provider_guard_does_nothing_outside_production(): void
    {
        config(['app.debug' => true]);

        $provider = new AppServiceProvider($this->app);
        $guard = new ReflectionMethod($provider, 'guardProductionConfiguration');
        $guard->setAccessible(true);

        $guard->invoke($provider); // would throw in production; the testing env must be left alone
        $this->assertTrue(true);
    }
}
