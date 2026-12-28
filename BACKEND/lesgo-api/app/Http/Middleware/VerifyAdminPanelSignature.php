<?php

namespace App\Http\Middleware;

use App\Models\User;
use Closure;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\Log;
use Symfony\Component\HttpFoundation\Response;

/**
 * Lets the admin panel's server act as one of its admins. The panel signs the
 * method, path, time, a one-time nonce and the exact body, so a request can be
 * neither altered, replayed nor sent to another order.
 */
class VerifyAdminPanelSignature
{
    private const MIN_SECRET_LENGTH = 32;

    private const WINDOW_SECONDS = 60;

    public function handle(Request $request, Closure $next): Response
    {
        $secret = (string) config('services.admin_panel.secret');
        if (strlen($secret) < self::MIN_SECRET_LENGTH) {
            Log::error('Admin panel request refused: ADMIN_PANEL_API_SECRET is missing or too short.');

            return $this->refuse('Invalid signature.', 401);
        }

        $timestamp = (string) $request->header('X-Panel-Timestamp');
        $nonce = (string) $request->header('X-Panel-Nonce');
        $expected = hash_hmac('sha256', implode("\n", [
            'v1', $request->getMethod(), $request->getPathInfo(), $timestamp, $nonce, $request->getContent(),
        ]), $secret);

        if (! hash_equals($expected, (string) $request->header('X-Panel-Signature'))
            || ! ctype_digit($timestamp)
            || abs(now()->timestamp - (int) $timestamp) > self::WINDOW_SECONDS
            || strlen($nonce) < 16
            || ! Cache::add('admin-panel-nonce:'.hash('sha256', $nonce), 1, self::WINDOW_SECONDS * 2 + 1)) {
            return $this->refuse('Invalid signature.', 401);
        }

        $adminId = $request->json('admin_id');
        $admin = is_int($adminId) ? User::find($adminId) : null;
        if (! $admin?->isAdmin() || $admin->is_active === false) {
            return $this->refuse('This account may not change orders.', 403);
        }

        $request->setUserResolver(fn () => $admin);

        return $next($request);
    }

    private function refuse(string $message, int $status): JsonResponse
    {
        return response()->json(['success' => false, 'message' => $message], $status);
    }
}
