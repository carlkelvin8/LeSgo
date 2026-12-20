<?php

namespace App\Providers;

use App\Events\OrderStatusChanged;
use App\Events\PaymentRefunded;
use App\Listeners\LogOrderStatusChange;
use App\Listeners\LogPaymentRefund;
use App\Services\PendingWorkService;
use Illuminate\Auth\Notifications\ResetPassword;
use Illuminate\Support\Facades\Event;
use Illuminate\Support\Facades\View;
use Illuminate\Support\ServiceProvider;

class AppServiceProvider extends ServiceProvider
{
    public function register(): void
    {
        //
    }

    public function boot(): void
    {
        $this->guardProductionConfiguration();
        \App\Support\ProxyTrust::configure();

        View::composer('admin.layouts.app', function ($view) {
            $admin = auth()->user();
            $summary = $admin ? app(PendingWorkService::class)->summary($admin) : ['total' => 0, 'items' => []];

            // Pop the reminder up once per sign-in; the banner stays on every page.
            $popup = $summary['total'] > 0 && ! session('pending_work_popup_shown');
            if ($popup) {
                session()->put('pending_work_popup_shown', true);
            }

            $view->with('pendingWork', $summary)->with('showPendingPopup', $popup);
        });

        ResetPassword::createUrlUsing(function (object $notifiable, string $token): string {
            return route('admin.password.reset', [
                'token' => $token,
                'email' => $notifiable->getEmailForPasswordReset(),
            ]);
        });

        Event::listen(OrderStatusChanged::class, LogOrderStatusChange::class);
        Event::listen(PaymentRefunded::class, LogPaymentRefund::class);
    }

    /**
     * Refuse to serve HTTP with an unsafe production configuration. Console commands (migrations,
     * config:cache during a build) are not blocked; run `php artisan lesgo-admin:preflight` in the
     * deploy pipeline instead.
     */
    protected function guardProductionConfiguration(): void
    {
        if (! $this->app->isProduction() || $this->app->runningInConsole()) {
            return;
        }

        $problems = \App\Support\ProductionGuard::problems();

        if ($problems !== []) {
            \Illuminate\Support\Facades\Log::critical('Unsafe production configuration', ['problems' => $problems]);

            throw new \RuntimeException('Unsafe production configuration: '.implode(' ', $problems));
        }
    }
}
