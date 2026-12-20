<?php

namespace Tests\Feature;

use App\Support\ProxyTrust;
use Illuminate\Http\Middleware\TrustProxies;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\URL;
use Tests\TestCase;

/**
 * Independent review H2: with TRUSTED_PROXIES set, a client-supplied X-Forwarded-Host must not change
 * the host the app sees, and in production generated links (e.g. password-reset) must use APP_URL.
 */
class ProxyTrustTest extends TestCase
{
    protected function tearDown(): void
    {
        TrustProxies::flushState();
        URL::forceRootUrl(null);
        URL::forceScheme(null);
        parent::tearDown();
    }

    private function throughTrustProxies(Request $request): Request
    {
        $seen = null;
        $this->app->make(TrustProxies::class)->handle($request, function (Request $r) use (&$seen) {
            $seen = $r;

            return response('ok');
        });

        return $seen;
    }

    public function test_forwarded_host_is_never_trusted_but_client_ip_is(): void
    {
        config(['app.trusted_proxies' => '*']);
        ProxyTrust::configure();

        $request = Request::create('http://admin.example.com/', 'GET', server: [
            'REMOTE_ADDR' => '10.0.0.5',
            'HTTP_X_FORWARDED_FOR' => '203.0.113.9',
            'HTTP_X_FORWARDED_PROTO' => 'https',
            'HTTP_X_FORWARDED_HOST' => 'evil.example',
        ]);
        $seen = $this->throughTrustProxies($request);

        $this->assertSame('203.0.113.9', $seen->ip(), 'real client IP from the trusted proxy');
        $this->assertTrue($seen->isSecure(), 'scheme from X-Forwarded-Proto');
        $this->assertNotSame('evil.example', $seen->getHost(), 'X-Forwarded-Host must be ignored');
    }

    public function test_without_trusted_proxies_forwarded_headers_are_ignored(): void
    {
        config(['app.trusted_proxies' => '']);
        ProxyTrust::configure();

        $seen = $this->throughTrustProxies(Request::create('http://admin.example.com/', 'GET', server: [
            'REMOTE_ADDR' => '10.0.0.5', 'HTTP_X_FORWARDED_FOR' => '203.0.113.9',
        ]));

        $this->assertSame('10.0.0.5', $seen->ip());
    }

    public function test_production_links_are_pinned_to_app_url(): void
    {
        config(['app.url' => 'https://admin.example.com', 'app.trusted_proxies' => '*']);
        $this->app['env'] = 'production';
        ProxyTrust::configure();

        // Even if the current request arrived with a different host, generated links use APP_URL.
        $this->app['request']->headers->set('host', 'evil.example');
        $this->assertStringStartsWith('https://admin.example.com/', route('admin.password.reset', ['token' => 't', 'email' => 'a@b.c']));
    }
}
