<?php

namespace App\Services;

use App\Models\User;
use Illuminate\Support\Facades\Http;

class GoogleIdentityVerifier
{
    public function verify(string $token): ?array
    {
        $clientIds = array_values(array_unique(array_filter([
            config('services.google.client_id'),
            config('services.google.mobile_client_id'),
        ])));
        if ($clientIds === []) {
            return null;
        }
        try {
            $response = Http::timeout(10)->get('https://oauth2.googleapis.com/tokeninfo', ['id_token' => $token]);
            if (!$response->successful()) {
                return null;
            }
            $identity = $response->json();
            if (!is_array($identity) || !in_array((string) ($identity['aud'] ?? ''), $clientIds, true)
                || empty($identity['sub']) || empty($identity['email'])
                || !filter_var($identity['email_verified'] ?? false, FILTER_VALIDATE_BOOL)) {
                return null;
            }
            return $identity;
        } catch (\Throwable $e) {
            return null;
        }
    }

    public function matches(User $user, string $token): bool
    {
        $identity = $this->verify($token);
        return $identity !== null && !empty($user->google_id)
            && hash_equals((string) $user->google_id, (string) $identity['sub'])
            && strcasecmp($user->email, $identity['email']) === 0;
    }
}
