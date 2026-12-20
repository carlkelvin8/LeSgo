<?php

namespace Database\Seeders;

use App\Models\User;
use Illuminate\Database\Console\Seeds\WithoutModelEvents;
use Illuminate\Database\Seeder;

class DatabaseSeeder extends Seeder
{
    use WithoutModelEvents;

    /**
     * Seed the application's database.
     */
    public function run(): void
    {
        // User::factory(10)->create();

        // Never create the known-password development admin on a deployed
        // environment. It is only useful in local and automated test runs.
        if (app()->environment(['local', 'testing'])) {
            User::firstOrCreate(
                ['email' => 'admin@lesgo.test'],
                [
                    'name' => 'Admin User',
                    'email_verified_at' => now(),
                    'password' => \Illuminate\Support\Facades\Hash::make('admin123'),
                    'remember_token' => \Illuminate\Support\Str::random(10),
                    'role' => 'admin',
                    'phone_number' => '+639000000001',
                ]
            );
        }

        // These known-password accounts must only exist in an isolated preview
        // or local environment. Leave SEED_TEST_ACCOUNTS unset in production.
        if (config('app.seed_test_accounts')) {
            $this->call(TestMerchantSeeder::class); // refuses on its own in production
        }

        // Other catalog/content seeders remain disabled per request.
        // $this->call([
        //     CustomerSeeder::class,
        //     ServiceSeeder::class,
        //     RestaurantSeeder::class,
        //     CagayanValleySeeder::class,
        //     LesbuySeeder::class,
        //     DriverSeeder::class,
        //     MissionTemplateSeeder::class,
        //     VoucherSeeder::class,
        // ]);
    }
}
