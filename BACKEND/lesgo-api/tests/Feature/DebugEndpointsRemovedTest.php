<?php

namespace Tests\Feature;

use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

class DebugEndpointsRemovedTest extends TestCase
{
    use RefreshDatabase;

    public function test_version_disclosing_and_test_endpoints_are_gone(): void
    {
        $this->getJson('/api/v1/ping-legacy')->assertNotFound();
        $this->get('/test')->assertNotFound();
    }

    public function test_health_endpoint_does_not_disclose_runtime_versions(): void
    {
        $body = (string) $this->getJson('/api/v1/health')->getContent();

        $this->assertStringNotContainsString(PHP_VERSION, $body);
        $this->assertStringNotContainsStringIgnoringCase('laravel_version', $body);
    }
}
