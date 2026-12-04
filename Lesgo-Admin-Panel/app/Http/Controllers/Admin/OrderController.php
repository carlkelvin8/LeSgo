<?php

namespace App\Http\Controllers\Admin;

use App\Http\Controllers\Controller;
use App\Http\Requests\Admin\UpdateOrderStatusRequest;
use App\Models\Order;
use App\Models\OrderTrackingEvent;
use App\Services\ApiOrderStatusGateway;
use App\Traits\SearchEscaping;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Storage;

class OrderController extends Controller
{
    use SearchEscaping;
    public function index(Request $request)
    {
        $query = Order::with(['customer', 'partner', 'driver.user', 'service'])
            ->withItemsTotal();

        if ($request->filled('search')) {
            $search = $this->escapeLikePattern($request->search);
            $this->applySearch($query, $search);
        }

        if ($request->status === 'unresolved') {
            $query->unresolved();
        } elseif ($request->filled('status')) {
            $query->where('status', $request->status);
        }

        if ($request->filled('payment_status')) {
            $query->where('payment_status', $request->payment_status);
        }

        if ($request->filled('date_from')) {
            $query->where('created_at', '>=', $request->date_from);
        }

        if ($request->filled('date_to')) {
            $query->where('created_at', '<=', $request->date_to.' 23:59:59');
        }

        // The longest-waiting booking comes first when clearing the backlog.
        $request->status === 'unresolved' ? $query->oldest() : $query->latest();
        $orders = $query->paginate(20)->withQueryString();

        return view('admin.orders.index', compact('orders'));
    }

    /**
     * Order number, customer or store. The id is only compared when the term
     * is a number: on PostgreSQL comparing an integer column with text fails.
     */
    private function applySearch($query, string $search): void
    {
        $term = '%'.mb_strtolower($search).'%';
        $query->where(function ($q) use ($search, $term) {
            $orderId = ltrim(trim($search), '#');
            if (ctype_digit($orderId)) {
                $q->orWhere('id', (int) $orderId);
            }
            $q->orWhereHas('customer', fn ($cq) => $cq->whereRaw('LOWER(name) LIKE ?', [$term]))
                ->orWhereHas('partner', fn ($pq) => $pq->whereRaw('LOWER(name) LIKE ?', [$term]));
        });
    }

    public function show(Order $order)
    {
        $order->load(['customer', 'partner', 'driver.user', 'service', 'payments', 'trackingEvents.user', 'lesbuyItems']);

        return view('admin.orders.show', compact('order'));
    }

    public function updateStatus(UpdateOrderStatusRequest $request, Order $order, ApiOrderStatusGateway $gateway)
    {
        $validated = $request->validated();
        $previousStatus = $order->status;

        // The API applies the money rules (settlement, rider hold, refunds).
        $result = $gateway->change(
            $request->user(),
            $order,
            $validated['status'],
            $validated['cancel_reason'] ?? null,
        );

        if (! $result['ok']) {
            return redirect()->route('admin.orders.show', $order)
                ->withErrors(['status' => $result['message']]);
        }

        OrderTrackingEvent::create([
            'order_id' => $order->id,
            'user_id' => auth()->id(),
            'event_type' => 'order_status_changed',
            'event_title' => 'Status changed to '.str_replace('_', ' ', $validated['status']),
            'event_description' => "Admin changed the order status from {$previousStatus} to {$validated['status']}.",
            'event_category' => 'order',
            'metadata' => ['from' => $previousStatus, 'to' => $validated['status']],
            'is_visible_to_customer' => true,
            'is_milestone' => in_array($validated['status'], ['accepted', 'picked_up', 'completed', 'cancelled'], true),
            'event_time' => now(),
        ]);

        return redirect()->route('admin.orders.show', $order)
            ->with('success', $result['message']);
    }

    public function uploadProof(Request $request, Order $order)
    {
        $validated = $request->validate([
            'proof_images.*' => 'required|image|mimes:jpg,jpeg,png,webp|max:5120',
            'proof_images' => 'required|array|min:1',
        ]);

        $disk = config('filesystems.default') === 's3' ? 's3' : 'public';
        $urls = $order->proof_images ?? [];
        foreach ($request->file('proof_images') as $file) {
            $path = $file->store('order-proofs/'.$order->id, $disk);
            $urls[] = Storage::disk($disk)->url($path);
        }
        $order->update(['proof_images' => $urls, 'proof_uploaded_at' => now()]);

        return redirect()->route('admin.orders.show', $order)->with('success', 'Proof images uploaded.');
    }

    public function export(Request $request)
    {
        $query = Order::with(['customer', 'partner', 'driver.user', 'service'])->withItemsTotal();

        if ($request->filled('search')) {
            $search = $this->escapeLikePattern($request->search);
            $this->applySearch($query, $search);
        }

        if ($request->status === 'unresolved') {
            $query->unresolved();
        } elseif ($request->filled('status')) {
            $query->where('status', $request->status);
        }

        if ($request->filled('payment_status')) {
            $query->where('payment_status', $request->payment_status);
        }

        if ($request->filled('date_from')) {
            $query->where('created_at', '>=', $request->date_from);
        }

        if ($request->filled('date_to')) {
            $query->where('created_at', '<=', $request->date_to.' 23:59:59');
        }

        $headers = [
            'Content-Type' => 'text/csv',
            'Content-Disposition' => 'attachment; filename="orders_export_' . now()->format('Y-m-d_His') . '.csv"',
            'Cache-Control' => 'no-cache, no-store, must-revalidate',
        ];

        $callback = function () use ($query) {
            $file = fopen('php://output', 'w');
            fputcsv($file, ['Order ID', 'Customer', 'Service', 'Partner', 'Driver', 'Status', 'Payment Method', 'Payment', 'Fare', 'Total', 'Date']);

            $query->latest()->chunk(500, function ($orders) use ($file) {
                foreach ($orders as $order) {
                    fputcsv($file, [
                        $order->id,
                        $order->customer?->name ?? 'N/A',
                        $order->service?->name ?? 'N/A',
                        $order->partner?->name ?? 'N/A',
                        $order->driver?->user?->name ?? 'N/A',
                        $order->statusLabel(),
                        $order->payment_method ?? 'cash',
                        $order->paymentDisplay()['label'],
                        $order->actual_fare ?? $order->estimated_fare,
                        $order->totalAmount(),
                        $order->created_at->format('Y-m-d H:i:s'),
                    ]);
                }
            });

            fclose($file);
        };

        return response()->stream($callback, 200, $headers);
    }
}
