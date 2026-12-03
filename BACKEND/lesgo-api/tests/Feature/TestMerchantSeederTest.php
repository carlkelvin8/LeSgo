<?php

namespace Tests\Feature;

use App\Models\User;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Hash;
use Tests\TestCase;

class TestMerchantSeederTest extends TestCase
{
    use RefreshDatabase;

    public function test_demo_accounts_are_not_seeded_by_default(): void
    {
        config(['app.seed_test_accounts' => false]);

        $this->seed();

        $this->assertDatabaseMissing('users', ['email' => 'merchant@test.com']);
        $this->assertDatabaseMissing('users', ['email' => 'testrider@lesgo.com']);
    }

    /**
     * The seeder's password is in a public repository and the seeder restores deleted accounts and
     * resets their password on every run, so it must never run against production, flag or not.
     */
    public function test_demo_accounts_are_never_seeded_in_production_even_when_enabled(): void
    {
        config(['app.seed_test_accounts' => true]);
        $this->app['env'] = 'production';

        // Exactly what the deploy build runs.
        $this->artisan('db:seed', ['--force' => true])->assertSuccessful();

        $this->assertDatabaseMissing('users', ['email' => 'merchant@test.com']);
        $this->assertDatabaseMissing('users', ['email' => 'testrider@lesgo.com']);
    }

    public function test_seeding_in_production_does_not_reset_an_existing_demo_account(): void
    {
        $existing = User::factory()->create([
            'email' => 'testrider@lesgo.com',
            'role' => 'driver',
            'password' => Hash::make('operator-changed-it'),
        ]);
        $existing->delete();
        config(['app.seed_test_accounts' => true]);
        $this->app['env'] = 'production';

        $this->artisan('db:seed', ['--force' => true, '--class' => 'TestMerchantSeeder'])->assertSuccessful();

        $row = User::withTrashed()->where('email', 'testrider@lesgo.com')->firstOrFail();
        $this->assertTrue($row->trashed(), 'a deleted demo account stays deleted');
        $this->assertTrue(Hash::check('operator-changed-it', $row->password), 'its password is not reset');
    }

    public function test_test_rider_seeder_refuses_in_production(): void
    {
        $this->app['env'] = 'production';

        $this->artisan('db:seed', ['--force' => true, '--class' => 'TestRiderSeeder'])->assertSuccessful();

        $this->assertDatabaseMissing('users', ['email' => 'rider@gmail.com']);
    }

    public function test_demo_accounts_are_seeded_when_explicitly_enabled(): void
    {
        config(['app.seed_test_accounts' => true]);

        $this->seed();

        $merchant = User::where('email', 'merchant@test.com')->firstOrFail();
        $rider = User::where('email', 'testrider@lesgo.com')->firstOrFail();

        $this->assertSame('partner_admin', $merchant->role);
        $this->assertTrue(Hash::check('Password123!', $merchant->password));
        $this->assertSame('driver', $rider->role);
        $this->assertTrue(Hash::check('TestRider123!', $rider->password));
    }
}
