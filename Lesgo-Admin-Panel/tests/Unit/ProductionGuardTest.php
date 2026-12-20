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
    private function safeConfig(): void
    {
        config([
            'app.debug' => false,
            'app.key' => 'base64:'.base64_encode(random_bytes(32)),
            'app.url' => 'https://admin.example.com',
            'session.secure' => true,
            'session.http_only' => true,
        ]);
    }

    public function test_safe_configuration_has_no_problems(): void
    {
        $this->safeConfig();

        $this->assertSame([], ProductionGuard::problems());
    }

    public function test_every_unsafe_setting_is_reported_without_leaking_values(): void
    {
        config([
            'app.debug' => true,
            'app.key' => '',
            'app.url' => 'http://insecure.example.com',
            'session.secure' => null,
            'session.http_only' => false,
        ]);

        $problems = ProductionGuard::problems();

        $this->assertCount(5, $problems);
        $this->assertStringNotContainsString('insecure.example.com', implode(' ', $problems));
    }

    /** The real AppServiceProvider call site: unsafe production config must refuse to serve HTTP. */
    public function test_provider_refuses_to_serve_http_with_unsafe_production_config(): void
    {
        $this->safeConfig();
        config(['session.secure' => null]); // the admin-specific risk: cookie not marked Secure

        $this->app['env'] = 'production';
        $inConsole = new ReflectionProperty($this->app, 'isRunningInConsole');
        $inConsole->setAccessible(true);
        $inConsole->setValue($this->app, false);

        $provider = new AppServiceProvider($this->app);
        $guard = new ReflectionMethod($provider, 'guardProductionConfiguration');
        $guard->setAccessible(true);

        $this->expectException(RuntimeException::class);
        $this->expectExceptionMessage('SESSION_SECURE_COOKIE');
        $guard->invoke($provider);
    }

    public function test_provider_allows_a_safe_production_config_and_ignores_non_production(): void
    {
        $provider = new AppServiceProvider($this->app);
        $guard = new ReflectionMethod($provider, 'guardProductionConfiguration');
        $guard->setAccessible(true);

        config(['app.debug' => true]);
        $guard->invoke($provider); // testing env: ignored

        $this->safeConfig();
        $this->app['env'] = 'production';
        $inConsole = new ReflectionProperty($this->app, 'isRunningInConsole');
        $inConsole->setAccessible(true);
        $inConsole->setValue($this->app, false);
        $guard->invoke($provider); // safe production config: no exception

        $this->assertTrue(true);
    }
}
