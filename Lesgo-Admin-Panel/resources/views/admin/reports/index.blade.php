@extends('admin.layouts.app')
@section('title', 'Reports - LesGo Admin')
@section('header', 'Reports')

@section('actions')
<form method="POST" action="{{ route('admin.reports.generate') }}" class="flex flex-wrap items-end gap-2">@csrf<label class="text-xs text-gray-500">From<input type="date" name="date_from" value="{{ request('date_from', now(\App\Models\DailyReport::TIMEZONE)->subDay()->toDateString()) }}" max="{{ now(\App\Models\DailyReport::TIMEZONE)->toDateString() }}" required class="block border rounded-lg px-3 py-2 text-sm"></label><label class="text-xs text-gray-500">To<input type="date" name="date_to" value="{{ request('date_to', now(\App\Models\DailyReport::TIMEZONE)->subDay()->toDateString()) }}" max="{{ now(\App\Models\DailyReport::TIMEZONE)->toDateString() }}" class="block border rounded-lg px-3 py-2 text-sm"></label><button class="bg-blue-600 hover:bg-blue-700 text-white px-4 py-2 rounded-lg text-sm"><i class="fas fa-rotate mr-1"></i> Generate</button></form>
<a href="{{ route('admin.reports.export', request()->only(['date_from', 'date_to'])) }}" class="bg-green-600 hover:bg-green-700 text-white px-4 py-2 rounded-lg text-sm"><i class="fas fa-download mr-1"></i> Export CSV</a>
<a href="{{ route('admin.reports.revenue') }}" class="bg-purple-600 hover:bg-purple-700 text-white px-4 py-2 rounded-lg text-sm"><i class="fas fa-chart-line mr-1"></i> Revenue Analytics</a>
@endsection

@section('content')
<div class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-6 mb-8">
    <div class="bg-white rounded-xl shadow-sm p-6 border-l-4 border-blue-500">
        <p class="text-sm text-gray-500">Orders (30d)</p>
        <p class="text-2xl font-bold text-gray-800">{{ number_format($liveSummary['orders_30d']) }}</p>
    </div>
    <div class="bg-white rounded-xl shadow-sm p-6 border-l-4 border-green-500">
        <p class="text-sm text-gray-500">Revenue (30d)</p>
        <p class="text-2xl font-bold text-gray-800">₱{{ number_format($liveSummary['revenue_30d'], 2) }}</p>
    </div>
    <div class="bg-white rounded-xl shadow-sm p-6 border-l-4 border-purple-500">
        <p class="text-sm text-gray-500">Paid Transactions (30d)</p>
        <p class="text-2xl font-bold text-gray-800">{{ number_format($liveSummary['transactions_30d']) }}</p>
    </div>
    <div class="bg-white rounded-xl shadow-sm p-6 border-l-4 border-orange-500">
        <p class="text-sm text-gray-500">New Users (30d)</p>
        <p class="text-2xl font-bold text-gray-800">{{ number_format($liveSummary['new_users_30d']) }}</p>
    </div>
</div>

<div class="bg-white rounded-xl shadow-sm p-4 mb-6">
    <x-filter-panel action="{{ request()->url() }}">
        <x-filter-input name="date_from" label="Date From" type="date" value="{{ request('date_from') }}" />
        <x-filter-input name="date_to" label="Date To" type="date" value="{{ request('date_to') }}" />
    </x-filter-panel>
</div>

<div class="bg-white rounded-xl shadow-sm overflow-hidden">
    <div class="overflow-x-auto">
        <table class="responsive-table w-full text-sm">
            <thead class="bg-gray-50 border-b">
                <tr>
                    <th class="text-left px-6 py-3 text-gray-500 font-medium">Date</th>
                    <th class="text-right px-6 py-3 text-gray-500 font-medium">Total Orders</th>
                    <th class="text-right px-6 py-3 text-gray-500 font-medium">Completed</th>
                    <th class="text-right px-6 py-3 text-gray-500 font-medium">Cancelled</th>
                    <th class="text-right px-6 py-3 text-gray-500 font-medium">New Users</th>
                    <th class="text-right px-6 py-3 text-gray-500 font-medium">New Drivers</th>
                    <th class="text-right px-6 py-3 text-gray-500 font-medium">Revenue</th>
                    <th class="text-right px-6 py-3 text-gray-500 font-medium">Avg Fare</th>
                    <th class="text-right px-6 py-3 text-gray-500 font-medium">Actions</th>
                </tr>
            </thead>
            <tbody class="divide-y divide-gray-100">
                @forelse($reports as $report)
                    <tr class="hover:bg-gray-50">
                        <td class="px-6 py-4 font-medium text-gray-800">{{ $report->report_date->format('M d, Y') }}</td>
                        <td class="px-6 py-4 text-right text-gray-700">{{ number_format($report->total_orders) }}</td>
                        <td class="px-6 py-4 text-right">
                            <span class="text-green-600 font-medium">{{ number_format($report->completed_orders) }}</span>
                        </td>
                        <td class="px-6 py-4 text-right">
                            <span class="text-red-600 font-medium">{{ number_format($report->cancelled_orders) }}</span>
                        </td>
                        <td class="px-6 py-4 text-right text-gray-700">{{ number_format($report->new_users) }}</td>
                        <td class="px-6 py-4 text-right text-gray-700">{{ number_format($report->new_drivers) }}</td>
                        <td class="px-6 py-4 text-right font-medium text-gray-800">₱{{ number_format($report->total_revenue, 2) }}</td>
                        <td class="px-6 py-4 text-right text-gray-600">₱{{ number_format($report->avg_fare, 2) }}</td>
                        <td class="px-6 py-4 text-right">
                            <a href="{{ route('admin.reports.daily', $report->report_date->format('Y-m-d')) }}" class="text-blue-600 hover:text-blue-800" title="View Details"><i class="fas fa-eye"></i></a>
                        </td>
                    </tr>
                @empty
                    <tr><td colspan="9"><x-empty-state icon="fa-file-lines" title="No daily reports found" description="No reports match your current filters." /></td></tr>
                @endforelse
            </tbody>
        </table>
    </div>
    <div class="px-6 py-4 border-t">{{ $reports->links() }}</div>
</div>
@endsection
