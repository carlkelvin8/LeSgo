<?php

namespace App\Providers;

use App\Models\Order;
use App\Models\User;
use App\Models\Partner;
use App\Models\MenuItem;
use App\Models\MenuCategory;
use App\Policies\OrderPolicy;
use App\Policies\UserPolicy;
use App\Policies\PartnerPolicy;
use App\Policies\MenuItemPolicy;
use App\Policies\MenuCategoryPolicy;
use Illuminate\Cache\RateLimiting\Limit;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Gate;
use Illuminate\Support\Facades\Log;
use Illuminate\Support\Facades\RateLimiter;
use Illuminate\Support\ServiceProvider;

class AppServiceProvider extends ServiceProvider
{
    public function register(): void {}

    public function boot(): void
    {
        $this->guardProductionConfiguration();
        \App\Support\ProxyTrust::configure();
        $this->configureObjectStorage();
        $this->configureTestingSqliteMathFunctions();
        $this->configureModels();
        $this->configureRateLimiting();
        $this->configurePolicies();
        $this->configureGates();
        $this->configureQueryLogging();
    }

    /**
     * Refuse to serve HTTP traffic with an unsafe production configuration.
     * Console commands (migrations, config:cache during build) are not blocked;
     * run `php artisan lesgo:preflight` in the deploy pipeline instead.
     */
    protected function guardProductionConfiguration(): void
    {
        if (! app()->isProduction() || app()->runningInConsole()) {
            return;
        }

        $problems = \App\Support\ProductionGuard::requestBlockingProblems();

        if ($problems !== []) {
            Log::critical('Unsafe production configuration', ['problems' => $problems]);

            throw new \RuntimeException('Unsafe production configuration: '.implode(' ', $problems));
        }
    }

    /**
     * Hydrate object storage disks at runtime.
     * Required because config:cache bakes empty credentials during build,
     * and Laravel Cloud injects bucket settings via server env vars.
     */
    protected function configureObjectStorage(): void
    {
        if (isset($_SERVER['LARAVEL_CLOUD_DISK_CONFIG'])) {
            $disks = json_decode((string) $_SERVER['LARAVEL_CLOUD_DISK_CONFIG'], true);

            if (is_array($disks)) {
                foreach ($disks as $disk) {
                    if (! is_array($disk) || empty($disk['disk'])) {
                        continue;
                    }

                    $name = (string) $disk['disk'];

                    config([
                        "filesystems.disks.{$name}" => [
                            'driver'                  => 's3',
                            'key'                     => $disk['access_key_id'] ?? '',
                            'secret'                  => $disk['access_key_secret'] ?? '',
                            'bucket'                  => $disk['bucket'] ?? '',
                            'url'                     => $disk['url'] ?? null,
                            'endpoint'                => $disk['endpoint'] ?? null,
                            'region'                  => 'auto',
                            'use_path_style_endpoint' => false,
                            'retain_visibility'       => false,
                            'throw'                   => false,
                            'report'                  => false,
                        ],
                    ]);

                    if ($disk['is_default'] ?? false) {
                        config(['filesystems.default' => $name]);
                    }
                }
            }
        }

        $key = $this->runtimeEnv('AWS_ACCESS_KEY_ID');
        $secret = $this->runtimeEnv('AWS_SECRET_ACCESS_KEY');
        $bucket = $this->runtimeEnv('AWS_BUCKET');

        if ($key && $secret && $bucket) {
            config([
                'filesystems.disks.s3.key'               => $key,
                'filesystems.disks.s3.secret'            => $secret,
                'filesystems.disks.s3.bucket'            => $bucket,
                'filesystems.disks.s3.region'            => $this->runtimeEnv('AWS_DEFAULT_REGION') ?: 'auto',
                'filesystems.disks.s3.url'               => $this->runtimeEnv('AWS_URL') ?: config('filesystems.disks.s3.url'),
                'filesystems.disks.s3.endpoint'          => $this->runtimeEnv('AWS_ENDPOINT') ?: config('filesystems.disks.s3.endpoint'),
                'filesystems.disks.s3.retain_visibility' => false,
            ]);
        }

        $filesystemDisk = $this->runtimeEnv('FILESYSTEM_DISK');
        if ($filesystemDisk) {
            config(['filesystems.default' => $filesystemDisk]);
        }

        $mediaDisk = $this->runtimeEnv('MEDIA_DISK');
        if ($mediaDisk) {
            config(['filesystems.media_disk' => $mediaDisk]);
        }
    }

    protected function runtimeEnv(string $key): ?string
    {
        $value = $_SERVER[$key] ?? $_ENV[$key] ?? getenv($key);

        if ($value === false || $value === null || $value === '') {
            return null;
        }

        return (string) $value;
    }

    /**
     * SQLite omits the trigonometric functions used by the nearby-driver
     * distance query. Register them only for isolated SQLite test runs.
     */
    protected function configureTestingSqliteMathFunctions(): void
    {
        if (! app()->environment('testing') || config('database.default') !== 'sqlite') {
            return;
        }

        $pdo = DB::connection()->getPdo();
        if (! method_exists($pdo, 'sqliteCreateFunction')) {
            return;
        }

        $pdo->sqliteCreateFunction('radians', static fn ($degrees) => deg2rad((float) $degrees), 1);
        $pdo->sqliteCreateFunction('sin', static fn ($value) => sin((float) $value), 1);
        $pdo->sqliteCreateFunction('cos', static fn ($value) => cos((float) $value), 1);
        $pdo->sqliteCreateFunction('acos', static fn ($value) => acos((float) $value), 1);
    }

    /**
     * Prevent lazy loading in non-production to catch N+1 early.
     * Disable strict mode in production for safety.
     */
    protected function configureModels(): void
    {
        Model::shouldBeStrict(! app()->isProduction());
    }

    /**
     * Log queries that exceed 500ms in production, 200ms in other envs.
     */
    protected function configureQueryLogging(): void
    {
        $threshold = app()->isProduction() ? 500 : 200;

        DB::listen(function ($query) use ($threshold) {
            if ($query->time > $threshold) {
                Log::warning('Slow query detected', [
                    'sql'      => $query->sql,
                    'bindings' => $query->bindings,
                    'time_ms'  => $query->time,
                ]);
            }
        });
    }
    protected function configureRateLimiting(): void
    {
        // Rate limiting is now handled by RateLimitServiceProvider.
        // See: app/Providers/RateLimitServiceProvider.php
    }

    /**
     * Configure model policies.
     */
    protected function configurePolicies(): void
    {
        Gate::policy(User::class, UserPolicy::class);
        Gate::policy(Order::class, OrderPolicy::class);
        Gate::policy(Partner::class, PartnerPolicy::class);
        Gate::policy(MenuItem::class, MenuItemPolicy::class);
        Gate::policy(MenuCategory::class, MenuCategoryPolicy::class);
    }

    /**
     * Configure authorization gates.
     */
    protected function configureGates(): void
    {
        // Admin gate
        Gate::define('admin', function (User $user) {
            return $user->role === 'admin';
        });

        // Employer gate
        Gate::define('employer', function (User $user) {
            return in_array($user->role, ['employer', 'admin']);
        });

        // Driver gate
        Gate::define('driver', function (User $user) {
            return in_array($user->role, ['driver', 'admin']);
        });

        // Partner admin gate
        Gate::define('partner-admin', function (User $user) {
            return in_array($user->role, ['partner_admin', 'admin']);
        });
    }
}

