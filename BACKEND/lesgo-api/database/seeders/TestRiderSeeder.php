<?php

namespace Database\Seeders;

use App\Models\DriverProfile;
use App\Models\User;
use App\Models\Wallet;
use Illuminate\Database\Seeder;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Hash;

class TestRiderSeeder extends Seeder
{
    public function run(): void
    {
        // Known, public password: never on production.
        if (app()->isProduction()) {
            $this->command?->warn('TestRiderSeeder skipped: never seeds known-password accounts in production.');

            return;
        }

        DB::transaction(function () {
            $user = User::withTrashed()->firstOrNew(['email' => 'rider@gmail.com']);

            if ($user->exists && ($user->role !== 'driver' || $user->trashed())) {
                throw new \RuntimeException('This email belongs to another role or a deleted account.');
            }

            if (!$user->exists) {
                $user->fill([
                    'name' => 'Test Rider',
                    'role' => 'driver',
                    'is_active' => true,
                    'email_verified_at' => now(),
                ]);
            }

            $user->password = Hash::make('password');
            $user->save();

            DriverProfile::firstOrCreate(
                ['user_id' => $user->id],
                [
                    'status' => 'active',
                    'is_available' => false,
                    'vehicle_type' => 'motorcycle',
                    'total_trips' => 0,
                ]
            );

            Wallet::firstOrCreate(
                ['user_id' => $user->id],
                ['balance' => 0, 'currency' => 'PHP']
            );
        });

        $this->command?->info('Test rider ready: rider@gmail.com / password');
    }
}
