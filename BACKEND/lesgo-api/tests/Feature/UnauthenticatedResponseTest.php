<?php

namespace Tests\Feature;

use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

/**
 * Production returned 500 (not 401) for unauthenticated requests that do not send
 * `Accept: application/json` (seen in local PowerShell event logs, 2026-12-02 10:34). A 500 breaks
 * the apps' "refresh the token on 401" logic and hides auth failures in monitoring.
 */
class UnauthenticatedResponseTest extends TestCase
{
    use RefreshDatabase;

    public function test_protected_api_route_without_accept_header_returns_401_not_500(): void
    {
        $this->get('/api/v1/auth/me')->assertStatus(401);
        $this->get('/api/v1/orders')->assertStatus(401);
    }

    public function test_empty_or_bad_bearer_token_returns_401_not_500(): void
    {
        $this->withHeaders(['Authorization' => 'Bearer '])->get('/api/v1/auth/me')->assertStatus(401);
        $this->withHeaders(['Authorization' => 'Bearer not-a-real-token'])->get('/api/v1/orders')->assertStatus(401);
        $this->withHeaders(['Authorization' => 'Bearer '])->post('/api/v1/orders/estimate', [])->assertStatus(401);
    }

    public function test_json_clients_still_get_401(): void
    {
        $this->getJson('/api/v1/auth/me')->assertStatus(401);
    }
}
