<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\Order;
use App\Services\OrderWalletPaymentService;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;

class ReceiptController extends Controller
{
    /**
     * @OA\Get(
     *     path="/api/v1/orders/{id}/receipt",
     *     summary="Get receipt for a completed order",
     *     tags={"Orders"},
     *     security={{"sanctum":{}}},
     *     @OA\Parameter(name="id", in="path", required=true, @OA\Schema(type="integer")),
     *     @OA\Response(response=200, description="Order receipt",
     *         @OA\JsonContent(
     *             @OA\Property(property="data", type="object",
     *                 @OA\Property(property="order_id", type="integer"),
     *                 @OA\Property(property="transaction_id", type="string"),
     *                 @OA\Property(property="total_amount", type="number", format="float"),
     *                 @OA\Property(property="payment_method", type="string"),
     *                 @OA\Property(property="status", type="string")
     *             )
     *         )
     *     ),
     *     @OA\Response(response=403, ref="#/components/schemas/ErrorResponse")
     * )
     */
    public function show(Request $request, Order $order): JsonResponse
    {
        $user = $request->user();

        $allowed = $user->isAdmin()
            || (int) $user->id === (int) $order->customer_id
            || ($user->isDriver() && (int) optional($user->driverProfile)->id === (int) $order->driver_id);

        if (!$allowed) {
            return $this->error('Forbidden', 403);
        }

        $order->load(['service', 'customer', 'pickupAddress', 'dropoffAddress', 'lesbuyItems', 'payments']);

        $payment       = $order->payments->where('status', 'paid')->first();
        $transactionId = $payment?->provider_reference ?? 'N/A';
        $paidAt        = $payment?->paid_at ?? $order->completed_at;

        // The same rule the customer is charged by, so the receipt cannot differ from it.
        $total = OrderWalletPaymentService::resolvePayableAmount($order);
        $discount = (float) ($order->discount_amount ?? 0);
        $fare = (float) ($order->actual_fare ?? $order->estimated_fare ?? 0);
        $itemsTotal = round($total + $discount - $fare, 2);

        // The quote's lines, with the distance line taking up any change to the final fare.
        $quoted = $order->fare_breakdown ?? [];
        $serviceFee = min($fare, (float) ($quoted['service_fee'] ?? 0));
        $weightSurcharge = min($fare - $serviceFee, (float) ($quoted['weight_surcharge'] ?? 0));
        $baseFare = min(
            $fare - $serviceFee - $weightSurcharge,
            (float) ($quoted['base_fare'] ?? $order->service?->base_fare ?? 0)
        );

        return $this->success([
            'order_id'       => $order->id,
            'transaction_id' => $transactionId,
            'date'           => $paidAt ?? $order->created_at,
            'customer_name'  => $order->customer?->name ?? 'Customer',
            'service'        => $order->service?->name ?? 'Service',
            'pickup'         => $order->pickup_address ?? $order->pickupAddress?->address_line1 ?? 'N/A',
            'dropoff'        => $order->dropoff_address ?? $order->dropoffAddress?->address_line1 ?? 'N/A',
            'distance_km'    => round(($order->actual_distance_m ?: $order->estimated_distance_m) / 1000, 2),
            'items'          => $order->lesbuyItems->map(function ($item) {
                $price = (float) ($item->actual_price ?? $item->estimated_price ?? 0);

                return [
                    'name'     => $item->name,
                    'quantity' => $item->quantity,
                    'price'    => $price,
                    'total'    => round($item->quantity * $price, 2),
                ];
            }),
            'breakdown' => [
                'base_fare'        => round($baseFare, 2),
                'distance_fare'    => round($fare - $serviceFee - $weightSurcharge - $baseFare, 2),
                'service_fee'      => $serviceFee,
                'weight_surcharge' => $weightSurcharge,
                'delivery_fee'     => $fare,
                'items_total'      => $itemsTotal,
                'discount'         => $discount,
                'total_amount'     => $total,
            ],
            'payment_status' => $order->payment_status,
            'payment_method' => $order->payment_method,
            'status'         => $order->status,
        ]);
    }
}
