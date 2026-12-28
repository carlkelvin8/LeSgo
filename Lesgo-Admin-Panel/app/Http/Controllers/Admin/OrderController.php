<?php

namespace App\Http\Controllers\Admin;

use App\Http\Controllers\Controller;
use App\Http\Requests\Admin\UpdateOrderStatusRequest;
use App\Models\DailyReport;
use App\Models\Order;
use App\Services\ApiOrderStatusGateway;
use App\Support\CsvFormatter;
use App\Traits\SearchEscaping;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Storage;

class OrderController extends Controller
{
    use SearchEscaping;

    public function index(Request $request)
    {
        $query = Order::with(['customer', 'partner', 'driver']);

        if ($request->filled('search')) {
            $search = $this->escapeLikePattern($request->search);
            $query->where(function ($q) use ($search) {
                if (is_numeric($search)) {
                    $q->where('id', (int) $search);
                }
                $q->orWhereHas('customer', fn ($cq) => $cq->where('name', 'like', "%{$search}%"))
                    ->orWhereHas('partner', fn ($pq) => $pq->where('name', 'like', "%{$search}%"));
            });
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
            $query->where('created_at', '>=', DailyReport::dayBounds($request->input('date_from'))[0]);
        }

        if ($request->filled('date_to')) {
            $query->where('created_at', '<=', DailyReport::dayBounds($request->input('date_to'))[1]);
        }

        // The longest-waiting booking comes first when clearing the backlog.
        $request->status === 'unresolved' ? $query->oldest()->orderBy('id') : $query->latest()->orderByDesc('id');
        $orders = $query->paginate(20)->withQueryString();

        return view('admin.orders.index', compact('orders'));
    }

    public function show(Order $order)
    {
        $order->load(['customer', 'partner', 'driver.user', 'service', 'payments', 'trackingEvents.user', 'lesbuyItems']);

        return view('admin.orders.show', compact('order'));
    }

    public function updateStatus(UpdateOrderStatusRequest $request, Order $order, ApiOrderStatusGateway $gateway)
    {
        $validated = $request->validated();
        $status = $validated['status'];
        $result = $gateway->change($request->user(), $order, $status, $validated['cancel_reason'] ?? null);
        $redirect = redirect()->route('admin.orders.show', $order);

        if (! $result['ok']) {
            return $redirect->withErrors(['status' => $result['message']])->withInput();
        }

        // The API has already recorded the change in the order's timeline.
        return $redirect->with('success', $result['message']);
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
        $query = Order::with(['customer', 'partner', 'driver.user']);

        if ($request->filled('search')) {
            $search = $this->escapeLikePattern($request->search);
            $query->where(function ($q) use ($search) {
                if (is_numeric($search)) {
                    $q->where('id', (int) $search);
                }
                $q->orWhereHas('customer', fn ($cq) => $cq->where('name', 'like', "%{$search}%"))
                    ->orWhereHas('partner', fn ($pq) => $pq->where('name', 'like', "%{$search}%"));
            });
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
            $query->where('created_at', '>=', DailyReport::dayBounds($request->input('date_from'))[0]);
        }

        if ($request->filled('date_to')) {
            $query->where('created_at', '<=', DailyReport::dayBounds($request->input('date_to'))[1]);
        }

        $headers = [
            'Content-Type' => 'text/csv',
            'Content-Disposition' => 'attachment; filename="orders_export_'.now(DailyReport::TIMEZONE)->format('Y-m-d_His').'.csv"',
            'Cache-Control' => 'no-cache, no-store, must-revalidate',
        ];

        $callback = function () use ($query) {
            $file = fopen('php://output', 'w');
            fputcsv($file, ['Order ID', 'Customer', 'Partner', 'Driver', 'Status', 'Payment Status', 'Fare', 'Date']);

            $query->latest()->chunk(500, function ($orders) use ($file) {
                foreach ($orders as $order) {
                    fputcsv($file, [
                        $order->id,
                        CsvFormatter::cell($order->customer?->name ?? 'N/A'),
                        CsvFormatter::cell($order->partner?->name ?? 'N/A'),
                        CsvFormatter::cell($order->driver?->user?->name ?? 'N/A'),
                        CsvFormatter::cell($order->status),
                        CsvFormatter::cell($order->payment_status),
                        $order->actual_fare ?? $order->estimated_fare,
                        $order->created_at->inPhilippineTime()->format('Y-m-d H:i:s'),
                    ]);
                }
            });

            fclose($file);
        };

        return response()->stream($callback, 200, $headers);
    }
}
