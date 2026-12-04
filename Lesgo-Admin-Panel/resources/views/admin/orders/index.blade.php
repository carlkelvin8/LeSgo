@extends('admin.layouts.app')
@section('title', 'Orders - LesGo Admin')
@section('header', 'Orders Management')

@section('actions')
<a href="{{ route('admin.orders.export', request()->query()) }}" class="border border-gray-300 text-gray-700 hover:bg-gray-50 px-4 py-2 rounded-lg text-sm"><i class="fas fa-download mr-1"></i> Export CSV</a>
@endsection

@section('content')
<div class="bg-white rounded-xl shadow-sm p-4 mb-6">
    <x-filter-panel action="{{ request()->url() }}">
        <x-filter-input name="search" label="Search" placeholder="Search by ID, customer, partner..." value="{{ request('search') }}" />
        <x-filter-input name="status" label="Status" type="select" :options="['' => 'All statuses', 'unresolved' => 'All unresolved'] + \App\Models\Order::STATUS_LABELS" />
        <x-filter-input name="payment_status" label="Payment" type="select" :options="['' => 'All payments'] + \App\Models\Order::PAYMENT_STATUS_LABELS" />
        <x-filter-input name="date_from" label="From" type="date" />
        <x-filter-input name="date_to" label="To" type="date" />
    </x-filter-panel>
</div>

<div class="bg-white rounded-xl shadow-sm overflow-hidden">
    <div class="overflow-x-auto">
        <table class="responsive-table w-full text-sm">
            <thead class="bg-gray-50 border-b">
                <tr>
                    <th class="text-left px-6 py-3 text-gray-500 font-medium">Order #</th>
                    <th class="text-left px-6 py-3 text-gray-500 font-medium">Customer</th>
                    <th class="text-left px-6 py-3 text-gray-500 font-medium">Service / Store</th>
                    <th class="text-left px-6 py-3 text-gray-500 font-medium">Status</th>
                    <th class="text-left px-6 py-3 text-gray-500 font-medium">Payment</th>
                    <th class="text-left px-6 py-3 text-gray-500 font-medium">Total</th>
                    <th class="text-left px-6 py-3 text-gray-500 font-medium">Date</th>
                    <th class="text-right px-6 py-3 text-gray-500 font-medium">Actions</th>
                </tr>
            </thead>
            <tbody class="divide-y divide-gray-100">
                @forelse($orders as $order)
                    <tr class="hover:bg-gray-50">
                        <td class="px-6 py-4 font-medium text-blue-600">#{{ $order->id }}</td>
                        <td class="px-6 py-4 text-gray-700">{{ $order->customer?->name ?? 'N/A' }}</td>
                        <td class="px-6 py-4 text-gray-700">
                            <p>{{ $order->service?->name ?? 'N/A' }}</p>
                            @if($order->partner)<p class="text-xs text-gray-500">{{ $order->partner->name }}</p>@endif
                        </td>
                        <td class="px-6 py-4">
                            <x-status-badge :status="$order->status" :label="$order->statusLabel()" />
                        </td>
                        <td class="px-6 py-4">
                            @php $pay = $order->paymentDisplay(); @endphp
                            <x-status-badge :status="$pay['status']" :label="$pay['label']" />
                            <p class="text-xs text-gray-500 mt-1">{{ ucfirst($order->payment_method ?? 'cash') }}</p>
                        </td>
                        <td class="px-6 py-4">₱{{ number_format($order->totalAmount(), 2) }}</td>
                        <td class="px-6 py-4 text-gray-500 text-xs">{{ $order->created_at->format('M d, Y H:i') }}</td>
                        <td class="px-6 py-4 text-right">
                            <a href="{{ route('admin.orders.show', $order) }}" class="text-blue-600 hover:text-blue-800"><i class="fas fa-eye"></i></a>
                        </td>
                    </tr>
                @empty
                    <tr><td colspan="8"><x-empty-state icon="fa-shopping-cart" title="No orders found" description="There are no orders matching your criteria." /></td></tr>
                @endforelse
            </tbody>
        </table>
    </div>
    <div class="px-6 py-4 border-t">{{ $orders->links() }}</div>
</div>
@endsection
