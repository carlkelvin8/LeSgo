<?php

namespace Tests\Feature;

use App\Models\User;
use Illuminate\Http\UploadedFile;
use Tests\TestCase;

/** The profile photo is the live selfie from registration; users cannot replace it. */
class ProfilePhotoLockTest extends TestCase
{
    private function userWithSelfie(string $role): User
    {
        return User::factory()->create([
            'role' => $role,
            'profile_picture' => 'registrations/selfie.jpg',
            'profile_photo_url' => 'registrations/selfie.jpg',
        ]);
    }

    public function test_photo_upload_endpoint_is_refused_for_every_account_type(): void
    {
        foreach (['customer', 'driver', 'partner_admin'] as $role) {
            $user = $this->userWithSelfie($role);

            $this->actingAs($user, 'sanctum')
                ->post('/api/v1/auth/me/profile-picture', [
                    'profile_picture' => UploadedFile::fake()->image('new.jpg'),
                ], ['Accept' => 'application/json'])
                ->assertForbidden()
                ->assertJsonPath('error_code', 'PROFILE_PHOTO_LOCKED');

            $this->assertSame('registrations/selfie.jpg', $user->fresh()->getRawOriginal('profile_picture'));
        }
    }

    public function test_profile_update_refuses_a_new_image_and_ignores_a_photo_url(): void
    {
        $user = $this->userWithSelfie('customer');
        $this->actingAs($user, 'sanctum');

        $this->putJson('/api/v1/auth/me', [
            'profile_photo_url' => 'data:image/jpeg;base64,'.base64_encode('fake'),
        ])->assertForbidden()->assertJsonPath('error_code', 'PROFILE_PHOTO_LOCKED');

        $this->putJson('/api/v1/auth/me', [
            'name' => 'Renamed Customer',
            'profile_photo_url' => 'https://example.com/someone-else.jpg',
            'profile_picture' => 'uploads/other.jpg',
        ])->assertOk();

        $fresh = $user->fresh();
        $this->assertSame('Renamed Customer', $fresh->name);
        $this->assertSame('registrations/selfie.jpg', $fresh->getRawOriginal('profile_picture'));
        $this->assertSame('registrations/selfie.jpg', $fresh->getRawOriginal('profile_photo_url'));
    }

    public function test_registration_selfie_must_be_a_photo(): void
    {
        $pdf = UploadedFile::fake()->create('selfie.pdf', 10, 'application/pdf');

        $this->post('/api/v1/drivers/register', ['selfie' => $pdf], ['Accept' => 'application/json'])
            ->assertUnprocessable()->assertJsonValidationErrors('selfie');

        $this->post('/api/v1/auth/register', ['role' => 'partner_admin', 'selfie' => $pdf], ['Accept' => 'application/json'])
            ->assertUnprocessable()->assertJsonValidationErrors('selfie');

        $this->post('/api/v1/auth/register', ['role' => 'customer', 'selfie' => $pdf], ['Accept' => 'application/json'])
            ->assertUnprocessable()->assertJsonValidationErrors('selfie');
    }
}
