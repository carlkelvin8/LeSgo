<?php

use App\Http\Middleware\AdminMiddleware;
use App\Http\Middleware\AuditAdminAction;
use App\Http\Middleware\ContentSecurityPolicy;
use App\Http\Middleware\EnsureAdminPermission;
use App\Http\Middleware\PreventHtmlCaching;
use Illuminate\Foundation\Application;
use Illuminate\Foundation\Configuration\Exceptions;
use Illuminate\Foundation\Configuration\Middleware;
use Illuminate\Http\Request;

return Application::configure(basePath: dirname(__DIR__))
    ->withRouting(
        web: __DIR__.'/../routes/web.php',
        commands: __DIR__.'/../routes/console.php',
        health: '/up',
    )
    ->withMiddleware(function (Middleware $middleware): void {
        // Trusted proxies are configured in ProxyTrust (app/Support) (called from AppServiceProvider)
        // so they come from config (works with config:cache) and never trust X-Forwarded-Host.

        $middleware->web(append: [
            ContentSecurityPolicy::class,
            PreventHtmlCaching::class,
        ]);

        $middleware->alias([
            'admin' => AdminMiddleware::class,
            'admin.audit' => AuditAdminAction::class,
            'admin.permission' => EnsureAdminPermission::class,
        ]);
    })
    ->withExceptions(function (Exceptions $exceptions): void {
        $exceptions->shouldRenderJsonWhen(
            fn (Request $request) => $request->is('api/*') || $request->expectsJson(),
        );
    })->create();
