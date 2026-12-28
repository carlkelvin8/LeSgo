<?php

namespace App\Services;

use App\Models\Order;
use App\Models\User;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Http;
use Illuminate\Support\Facades\Log;
use Illuminate\Support\Str;

/**
 * Changes an order's status through the LesGo API instead of writing the row.
 *
 * Completing or cancelling an order moves money (the store's earnings, the
 * rider's fare and hold, customer refunds). That logic lives in the API, so the
 * admin panel asks the API to make the change as the signed-in admin. The API
 * and this panel share one database, so a single-use Sanctum token is written
 * for the admin, used for this one request, and deleted again.
 */
class ApiOrderStatusGateway
{
    private const TOKEN_NAME = 'admin-panel-order-status';

    /**
     * @return array{ok: bool, message: string}
     */
    public function change(User $admin, Order $order, string $status, ?string $reason = null): array
    {
        $baseUrl = rtrim(trim((string) config('services.lesgo_api.base_url')), '/');
        $url = parse_url($baseUrl);
        if (($url['scheme'] ?? null) !== 'https' || empty($url['host'])
            || isset($url['user']) || isset($url['query']) || isset($url['fragment'])) {
            return [
                'ok' => false,
                'message' => 'Order status changes are unavailable until the LesGo API URL is configured.',
            ];
        }

        $plain = Str::random(40);
        $tokenId = DB::table('personal_access_tokens')->insertGetId([
            'tokenable_type' => User::class,
            'tokenable_id' => $admin->id,
            'name' => self::TOKEN_NAME,
            'token' => hash('sha256', $plain),
            'abilities' => json_encode(['orders:status']),
            'expires_at' => now()->addMinute(),
            'created_at' => now(),
            'updated_at' => now(),
        ]);

        try {
            $response = Http::acceptJson()
                ->asJson()
                ->withToken($tokenId.'|'.$plain)
                ->withoutRedirecting()
                ->connectTimeout(5)
                ->timeout(20)
                ->patch($baseUrl.'/v1/orders/'.$order->id.'/status', array_filter([
                    'status' => $status,
                    'cancel_reason' => $status === 'cancelled' ? $reason : null,
                ], fn ($v) => $v !== null && $v !== ''));
        } catch (\Throwable $e) {
            Log::warning('Admin order status change could not reach the API.', [
                'order_id' => $order->id,
                'admin_user_id' => $admin->id,
                'exception' => $e::class,
            ]);

            return ['ok' => false, 'message' => 'Could not confirm the status change. Refresh the order before trying again.'];
        } finally {
            try {
                DB::table('personal_access_tokens')->where('id', $tokenId)->delete();
            } catch (\Throwable $exception) {
                Log::error('Could not remove the expiring order-status token.', [
                    'token_id' => $tokenId,
                    'exception' => $exception::class,
                ]);
            }
        }

        if ($response->successful() && $response->json('success') === true) {
            return ['ok' => true, 'message' => 'Order status updated successfully.'];
        }

        Log::info('API refused an admin order status change.', [
            'order_id' => $order->id,
            'status' => $status,
            'http_status' => $response->status(),
        ]);

        if (in_array($response->status(), [400, 403, 404, 409, 422], true)) {
            $message = $response->json('message');

            return ['ok' => false, 'message' => 'Not changed: '.(is_string($message) ? $message : 'The API refused this status change.')];
        }

        return ['ok' => false, 'message' => 'Could not confirm the status change. Refresh the order before trying again.'];
    }
}
