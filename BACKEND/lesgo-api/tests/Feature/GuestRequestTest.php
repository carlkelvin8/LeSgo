<?php

namespace Tests\Feature;

use Tests\TestCase;

/** The API has no login page, so a request without a login gets 401 whatever it says it accepts. */
class GuestRequestTest extends TestCase
{
    public function test_a_request_without_a_login_gets_401_even_without_an_accept_header(): void
    {
        $this->get('/api/v1/orders')->assertUnauthorized()->assertHeader('Content-Type', 'application/json');
    }

    public function test_an_invalid_token_gets_401_even_without_an_accept_header(): void
    {
        $this->get('/api/v1/orders', ['Authorization' => 'Bearer not-a-token'])->assertUnauthorized();
    }
}
