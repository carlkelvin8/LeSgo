<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Http\Requests\AdminPanelOrderStatusRequest;
use App\Models\Order;
use Illuminate\Http\JsonResponse;

class AdminPanelOrderController extends Controller
{
    /** Takes the plain id: binding a model would look the order up before the signature is checked. */
    public function updateStatus(AdminPanelOrderStatusRequest $request, int $orderId): JsonResponse
    {
        return app(OrderController::class)->updateStatus($request, Order::findOrFail($orderId));
    }
}
