<?php

namespace Tests\Feature;

use App\Models\User;
use App\Services\MediaStorageService;
use App\Services\RegistrationDocumentService;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\Hash;
use Tests\TestCase;

class ProfileUpdateSecurityTest extends TestCase
{
    private function customer(array $attributes = []): User
    {
        $user = User::factory()->create(array_merge([
            'role' => 'customer',
            'email' => 'owner@gmail.com',
            'phone_number' => '+639171234567',
            'password' => Hash::make('Correct-Horse-1'),
        ], $attributes));
        $this->actingAs($user, 'sanctum');

        return $user;
    }

    /** The photo is the registration selfie: a path sent from the app is ignored. */
    public function test_profile_picture_must_be_the_users_own_upload(): void
    {
        $user = $this->customer();
        $victim = User::factory()->create();

        foreach ([
            "uploads/profile/{$victim->id}/someone-else.jpg",
            "uploads/attendance/{$victim->id}/duty.jpg",
            "profile_pictures/{$victim->id}_1700000000.jpg",
            "uploads/profile/{$user->id}/../../attendance/{$victim->id}/duty.jpg",
            'https://evil.example/tracker.png',
        ] as $path) {
            $this->putJson('/api/v1/auth/me', ['profile_picture' => $path])->assertOk();
            $this->putJson('/api/v1/auth/me', ['profile_photo_url' => $path])->assertOk();
        }

        $this->assertNull($user->fresh()->getRawOriginal('profile_picture'));
    }

    public function test_echoed_profile_picture_does_not_replace_the_selfie(): void
    {
        $user = $this->customer(['profile_picture' => 'registrations/selfie.jpg']);
        $own = "uploads/profile/{$user->id}/me.jpg";

        $this->putJson('/api/v1/auth/me', [
            'profile_picture' => $own,
            'profile_photo_url' => "https://cdn.example/storage/{$own}",
        ])->assertOk();

        $this->assertSame('registrations/selfie.jpg', $user->fresh()->getRawOriginal('profile_picture'));
    }

    public function test_only_own_profile_paths_count_as_owned(): void
    {
        $this->assertTrue(MediaStorageService::isOwnedProfilePath(7, 'uploads/profile/7/a.jpg'));
        $this->assertTrue(MediaStorageService::isOwnedProfilePath(7, 'profile_pictures/7_1700000000.jpg'));
        $this->assertFalse(MediaStorageService::isOwnedProfilePath(7, 'uploads/profile/70/a.jpg'));
        $this->assertFalse(MediaStorageService::isOwnedProfilePath(7, 'profile_pictures/70_1.jpg'));
        $this->assertFalse(MediaStorageService::isOwnedProfilePath(7, 'uploads/document/7/id.jpg'));
        $this->assertFalse(MediaStorageService::isOwnedProfilePath(7, 'uploads/profile/7/../8/a.jpg'));
        $this->assertFalse(MediaStorageService::isOwnedProfilePath(7, null));
    }

    public function test_email_change_requires_the_current_password(): void
    {
        $user = $this->customer();

        $this->putJson('/api/v1/auth/me', ['email' => 'attacker@gmail.com'])
            ->assertStatus(422)->assertJsonPath('error_code', 'EMAIL_CHANGE_REQUIRES_PASSWORD');
        $this->putJson('/api/v1/auth/me', ['email' => 'attacker@gmail.com', 'current_password' => 'wrong'])
            ->assertStatus(422);
        $this->assertSame('owner@gmail.com', $user->fresh()->email);

        $this->putJson('/api/v1/auth/me', ['email' => 'new.owner@gmail.com', 'current_password' => 'Correct-Horse-1'])
            ->assertOk();
        $this->assertSame('new.owner@gmail.com', $user->fresh()->email);
    }

    public function test_resending_the_same_email_or_phone_needs_no_proof(): void
    {
        $user = $this->customer();

        $this->putJson('/api/v1/auth/me', [
            'name' => 'Same Person', 'email' => 'OWNER@gmail.com', 'phone_number' => '0917 123 4567',
        ])->assertOk();

        $this->assertSame('Same Person', $user->fresh()->name);
    }

    public function test_customer_phone_change_requires_a_verified_code_and_uses_it_once(): void
    {
        $user = $this->customer();
        $newPhone = '+639189998888';

        $this->putJson('/api/v1/auth/me', ['phone_number' => $newPhone])
            ->assertStatus(422)->assertJsonPath('error_code', 'PHONE_CHANGE_REQUIRES_OTP');
        $this->assertSame('+639171234567', $user->fresh()->phone_number);

        $key = RegistrationDocumentService::phoneVerificationCacheKey($newPhone);
        Cache::put($key, true, now()->addHour());

        $this->putJson('/api/v1/auth/me', ['phone_number' => $newPhone])->assertOk();
        $this->assertSame($newPhone, $user->fresh()->phone_number);
        $this->assertFalse(Cache::has($key));
    }
}
