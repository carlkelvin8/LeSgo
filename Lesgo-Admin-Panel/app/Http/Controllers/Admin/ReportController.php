<?php

namespace App\Http\Controllers\Admin;

use App\Http\Controllers\Controller;
use App\Models\DailyMetric;
use App\Models\DailyReport;
use App\Models\DriverProfile;
use App\Models\Order;
use App\Models\Payment;
use App\Models\RevenueAnalytics;
use App\Models\User;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Http\Request;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\DB;

class ReportController extends Controller
{
    public function index(Request $request)
    {
        $query = DailyReport::query();

        if ($request->filled('date_from')) {
            $query->whereDate('report_date', '>=', $request->date_from);
        }

        if ($request->filled('date_to')) {
            $query->whereDate('report_date', '<=', $request->date_to);
        }

        $reports = $query->orderByDesc('report_date')->paginate(20)->withQueryString();

        [$since] = DailyReport::dayBounds(now(DailyReport::TIMEZONE)->subDays(30)->toDateString());

        [$revenueQuery, $revenueSource] = $this->revenueSource($since);

        $liveSummary = [
            'orders_30d' => Order::where('created_at', '>=', $since)->count(),
            'revenue_30d' => $this->revenueOf($revenueQuery, $revenueSource),
            'transactions_30d' => (clone $revenueQuery)->count(),
            'new_users_30d' => User::where('created_at', '>=', $since)->count(),
            'new_drivers_30d' => DriverProfile::where('created_at', '>=', $since)->count(),
        ];

        return view('admin.reports.index', compact('reports', 'liveSummary'));
    }

    public function generate(Request $request)
    {
        $today = now(DailyReport::TIMEZONE)->toDateString();
        $validated = $request->validate([
            // Legacy single-date input (kept for backward compatibility).
            'report_date' => "nullable|date|before_or_equal:{$today}|required_without:date_from",
            // Range inputs.
            'date_from' => "nullable|date|before_or_equal:{$today}|required_without:report_date",
            'date_to' => "nullable|date|before_or_equal:{$today}|after_or_equal:date_from",
        ]);

        if (! empty($validated['report_date']) && empty($validated['date_from'])) {
            $from = Carbon::parse($validated['report_date'])->startOfDay();
            $to = $from->copy()->endOfDay();
            $isRange = false;
        } else {
            $from = Carbon::parse($validated['date_from'])->startOfDay();
            // A missing "to" means "just this one day".
            $to = isset($validated['date_to'])
                ? Carbon::parse($validated['date_to'])->endOfDay()
                : $from->copy()->endOfDay();
            $isRange = $from->toDateString() !== $to->toDateString();
        }

        // Cap the range so a huge window can't time out the request.
        if ($from->diffInDays($to) > 62) {
            return back()->withErrors([
                'date_to' => 'Date range is too large. Please generate at most 62 days at a time.',
            ])->withInput();
        }

        $days = [];
        for ($day = $from->copy(); $day->toDateString() <= $to->toDateString(); $day->addDay()) {
            $days[] = $day->toDateString();
        }

        DB::transaction(function () use ($days) {
            foreach ($days as $date) {
                $this->storeDayReport($date);
            }
        });

        if (! $isRange) {
            $date = $days[0];

            return redirect()->route('admin.reports.daily', $date)
                ->with('success', "Report for {$date} generated successfully.");
        }

        return redirect()->route('admin.reports.index', [
            'date_from' => $days[0],
            'date_to' => end($days),
        ])
            ->with('success', count($days)." daily reports generated ({$days[0]} to ".end($days).').');
    }

    /**
     * Compute and persist the DailyReport + DailyMetric + RevenueAnalytics
     * rows for a single calendar date (Y-m-d).
     */
    private function storeDayReport(string $date): void
    {
        [$start, $end] = DailyReport::dayBounds($date);

        $orders = Order::whereBetween('created_at', [$start, $end]);
        [$revenueQuery, $revenueSource] = $this->revenueSource($start, $end);

        $values = [
            'total_orders' => (clone $orders)->count(),
            'completed_orders' => (clone $orders)->where('status', 'completed')->count(),
            'cancelled_orders' => (clone $orders)->where('status', 'cancelled')->count(),
            ...$this->newAccounts($start, $end),
            'total_revenue' => $this->revenueOf($revenueQuery, $revenueSource),
            'avg_fare' => (clone $orders)->where('status', 'completed')->avg(DB::raw('COALESCE(actual_fare, estimated_fare)')) ?? 0,
            'total_distance_km' => (int) round((clone $orders)->where('status', 'completed')->sum('actual_distance_m') / 1000),
        ];

        $reportValues = [...$values, 'meta' => ['generated_by' => auth()->id(), 'generated_at' => now()->toIso8601String()]];
        $report = DailyReport::whereDate('report_date', $date)->first();
        if ($report) {
            $report->update($reportValues);
        } else {
            DailyReport::create(['report_date' => $date, ...$reportValues]);
        }

        foreach ([
            'total_orders' => $values['total_orders'],
            'completed_orders' => $values['completed_orders'],
            'cancelled_orders' => $values['cancelled_orders'],
            'new_users' => $values['new_users'],
            'new_drivers' => $values['new_drivers'],
            'total_revenue' => $values['total_revenue'],
        ] as $key => $value) {
            $metricType = str_contains($key, 'revenue') ? 'revenue' : 'operations';
            $metric = DailyMetric::whereDate('date', $date)
                ->where('metric_type', $metricType)
                ->where('metric_category', 'daily')
                ->where('metric_key', $key)
                ->first();
            if ($metric) {
                $metric->update(['metric_value' => $value]);
            } else {
                DailyMetric::create([
                    'date' => $date,
                    'metric_type' => $metricType,
                    'metric_category' => 'daily',
                    'metric_key' => $key,
                    'metric_value' => $value,
                ]);
            }
        }

        $transactionCount = (clone $revenueQuery)->count();
        $revenueKey = ['revenue_type' => 'gross', 'revenue_source' => 'orders', 'service_id' => null, 'partner_id' => null];
        $revenue = RevenueAnalytics::where($revenueKey)->whereDate('date', $date)->orderBy('id')->first()
            ?? new RevenueAnalytics(['date' => $date, ...$revenueKey]);
        $revenue->fill([
                'amount' => $values['total_revenue'],
                'currency' => 'PHP',
                'transaction_count' => $transactionCount,
                'average_transaction_value' => $transactionCount > 0 ? $values['total_revenue'] / $transactionCount : 0,
        ])->save();
    }

    /**
     * Counted like the API's nightly job, which fills the same daily report:
     * riders are not counted again as users.
     *
     * @return array{new_users: int, new_drivers: int}
     */
    private function newAccounts(\Carbon\Carbon $start, \Carbon\Carbon $end): array
    {
        $accounts = User::withTrashed()->whereBetween('created_at', [$start, $end]);

        return [
            'new_users' => (clone $accounts)->where('role', '!=', 'driver')->count(),
            'new_drivers' => (clone $accounts)->where('role', 'driver')->count(),
        ];
    }

    public function daily(Request $request, string $date)
    {
        [$start, $end] = DailyReport::dayBounds($date);

        // Always fetch the report's numbers live from orders/users/drivers so
        // the page (and its PDF) reflects real data, not stale stored values.
        $orders = Order::whereBetween('created_at', [$start, $end]);
        [$revenueQuery, $revenueSource] = $this->revenueSource($start, $end);

        $totalOrders = (clone $orders)->count();
        $completedOrders = (clone $orders)->where('status', 'completed')->count();
        $cancelledOrders = (clone $orders)->where('status', 'cancelled')->count();
        $totalRevenue = $this->revenueOf($revenueQuery, $revenueSource);
        $avgFare = (clone $orders)->where('status', 'completed')->avg(DB::raw('COALESCE(actual_fare, estimated_fare)')) ?? 0;
        $totalDistanceKm = (int) round((clone $orders)->where('status', 'completed')->sum('actual_distance_m') / 1000);

        $stored = DailyReport::where('report_date', $date)->first();

        $report = (object) [
            'report_date' => Carbon::parse($date),
            'total_orders' => $totalOrders,
            'completed_orders' => $completedOrders,
            'cancelled_orders' => $cancelledOrders,
            ...$this->newAccounts($start, $end),
            'total_revenue' => $totalRevenue,
            'avg_fare' => (float) $avgFare,
            'total_distance_km' => $totalDistanceKm,
            'meta' => $stored?->meta ?? [],
        ];

        $metrics = DailyMetric::whereDate('date', $date)
            ->get()
            ->groupBy('metric_type');

        $revenueDetails = RevenueAnalytics::whereDate('date', $date)
            ->select('revenue_type', DB::raw('SUM(amount) as total_amount'), DB::raw('SUM(transaction_count) as total_transactions'))
            ->groupBy('revenue_type')
            ->get();

        if ($revenueDetails->isEmpty() || (float) $revenueDetails->sum('total_amount') == 0) {
            $revenueDetails = collect([
                (object) [
                    'revenue_type' => 'gross',
                    'total_amount' => $totalRevenue,
                    'total_transactions' => (clone $revenueQuery)->count(),
                ],
            ]);
        }

        if ($request->boolean('print')) {
            return view('admin.reports.print', [
                'report' => $report,
                'completionRate' => $totalOrders > 0 ? round(($completedOrders / $totalOrders) * 100, 1) : 0,
                'cancelRate' => $totalOrders > 0 ? round(($cancelledOrders / $totalOrders) * 100, 1) : 0,
                'otherOrders' => max(0, $totalOrders - $completedOrders - $cancelledOrders),
                'revenueDetails' => $revenueDetails,
            ]);
        }

        return view('admin.reports.daily', compact('report', 'metrics', 'revenueDetails'));
    }

    public function revenue(Request $request)
    {
        $request->validate([
            'date_from' => 'nullable|date',
            'date_to' => 'nullable|date|after_or_equal:date_from',
        ]);

        $query = RevenueAnalytics::query();

        if ($request->filled('date_from')) {
            $query->where('date', '>=', $request->date_from);
        } else {
            $query->where('date', '>=', now(DailyReport::TIMEZONE)->subDays(30)->toDateString());
        }

        if ($request->filled('date_to')) {
            $query->where('date', '<=', $request->date_to);
        }

        if (! (clone $query)->exists()) {
            return $this->liveRevenue($request);
        }

        // LeSgo's share is part of the gross amount: list it, but never add it on top.
        $byTypeQuery = clone $query;
        $query->where('revenue_type', 'gross');

        $summary = (clone $query)
            ->select(
                DB::raw('SUM(amount) as total_revenue'),
                DB::raw('SUM(transaction_count) as total_transactions'),
                DB::raw('SUM(amount) * 1.0 / NULLIF(SUM(transaction_count), 0) as avg_transaction'),
                DB::raw('COUNT(DISTINCT date) as days_with_data')
            )
            ->first();

        // A stored analytics row that is all zeros is not real data (e.g. it was
        // written when the empty payments table was the revenue source). Fall
        // back to live revenue so the page always shows real numbers.
        if (! $summary || (float) $summary->total_revenue == 0) {
            return $this->liveRevenue($request);
        }

        $byType = $byTypeQuery
            ->select('revenue_type', DB::raw('SUM(amount) as total_amount'), DB::raw('SUM(transaction_count) as total_transactions'))
            ->groupBy('revenue_type')
            ->orderByDesc('total_amount')
            ->get();

        $bySource = (clone $query)
            ->select('revenue_source', DB::raw('SUM(amount) as total_amount'), DB::raw('SUM(transaction_count) as total_transactions'), DB::raw('SUM(amount) * 1.0 / NULLIF(SUM(transaction_count), 0) as avg_transaction'))
            ->groupBy('revenue_source')
            ->orderByDesc('total_amount')
            ->get();

        $byDate = (clone $query)
            ->select('date', DB::raw('SUM(amount) as total_amount'), DB::raw('SUM(transaction_count) as total_transactions'))
            ->groupBy('date')
            ->orderBy('date')
            ->get();

        return view('admin.reports.revenue', compact('summary', 'byType', 'bySource', 'byDate'));
    }

    public function export(Request $request)
    {
        $query = DailyReport::query();

        if ($request->filled('date_from')) {
            $query->whereDate('report_date', '>=', $request->date_from);
        }

        if ($request->filled('date_to')) {
            $query->whereDate('report_date', '<=', $request->date_to);
        }

        $reports = $query->orderByDesc('report_date')->get();

        $filename = 'daily_reports_'.now(DailyReport::TIMEZONE)->format('Y-m-d').'.csv';
        $headers = [
            'Content-Type' => 'text/csv',
            'Content-Disposition' => "attachment; filename=\"{$filename}\"",
        ];

        $callback = function () use ($reports) {
            $file = fopen('php://output', 'w');

            fputcsv($file, [
                'Date', 'Total Orders', 'Completed Orders', 'Cancelled Orders',
                'New Users', 'New Drivers', 'Total Revenue', 'Avg Fare', 'Total Distance (km)',
            ]);

            foreach ($reports as $report) {
                fputcsv($file, [
                    $report->report_date->format('Y-m-d'),
                    $report->total_orders,
                    $report->completed_orders,
                    $report->cancelled_orders,
                    $report->new_users,
                    $report->new_drivers,
                    $report->total_revenue,
                    $report->avg_fare,
                    $report->total_distance_km,
                ]);
            }

            fclose($file);
        };

        return response()->stream($callback, 200, $headers);
    }

    private function liveRevenue(Request $request)
    {
        $today = now(DailyReport::TIMEZONE);
        [$from] = DailyReport::dayBounds($request->date_from ?: $today->copy()->subDays(30)->toDateString());
        [, $to] = DailyReport::dayBounds($request->date_to ?: $today->toDateString());

        [$paid, $source] = $this->revenueSource($from, $to);

        $total = $this->revenueOf($paid, $source);
        $count = (int) (clone $paid)->count();

        if ($source === 'orders') {
            // DB-agnostic: DATE() is MySQL-only and fatals on Postgres
            // (laravel.cloud), so aggregate in PHP.
            $grouped = [];
            (clone $paid)->select('created_at', 'actual_fare', 'estimated_fare')
                ->get()
                ->each(function ($row) use (&$grouped) {
                    if (! $row->created_at) {
                        return;
                    }
                    $key = DailyReport::dayOf($row->created_at);
                    $grouped[$key] ??= ['total_amount' => 0.0, 'total_transactions' => 0];
                    $grouped[$key]['total_amount'] += (float) ($row->actual_fare ?? $row->estimated_fare ?? 0);
                    $grouped[$key]['total_transactions']++;
                });
            ksort($grouped);
            $byDate = collect($grouped)->map(fn ($v, $date) => (object) [
                'date' => Carbon::parse($date),
                'total_amount' => $v['total_amount'],
                'total_transactions' => $v['total_transactions'],
            ])->values();

            $bySource = (clone $paid)
                ->select('payment_method as revenue_source', DB::raw('SUM(COALESCE(actual_fare, estimated_fare, 0)) as total_amount'), DB::raw('COUNT(*) as total_transactions'), DB::raw('AVG(COALESCE(actual_fare, estimated_fare, 0)) as avg_transaction'))
                ->groupBy('payment_method')
                ->orderByDesc('total_amount')
                ->get();
        } else {
            // DB-agnostic: DATE() is MySQL-only and fatals on Postgres
            // (laravel.cloud), so aggregate in PHP.
            $grouped = [];
            (clone $paid)->select('paid_at', 'created_at', 'amount')
                ->get()
                ->each(function ($row) use (&$grouped) {
                    $ts = $row->paid_at ?? $row->created_at;
                    if (! $ts) {
                        return;
                    }
                    $key = DailyReport::dayOf($ts);
                    $grouped[$key] ??= ['total_amount' => 0.0, 'total_transactions' => 0];
                    $grouped[$key]['total_amount'] += (float) ($row->amount ?? 0);
                    $grouped[$key]['total_transactions']++;
                });
            ksort($grouped);
            $byDate = collect($grouped)->map(fn ($v, $date) => (object) [
                'date' => Carbon::parse($date),
                'total_amount' => $v['total_amount'],
                'total_transactions' => $v['total_transactions'],
            ])->values();

            $bySource = (clone $paid)
                ->select('method as revenue_source', DB::raw('SUM(amount) as total_amount'), DB::raw('COUNT(*) as total_transactions'), DB::raw('AVG(amount) as avg_transaction'))
                ->groupBy('method')
                ->orderByDesc('total_amount')
                ->get();
        }

        $byType = collect([
            (object) ['revenue_type' => 'gross', 'total_amount' => $total, 'total_transactions' => $count],
        ]);
        if ($source === 'orders') {
            $byType->push((object) [
                'revenue_type' => 'platform_fee',
                'total_amount' => (float) (clone $paid)->sum('platform_share'),
                'total_transactions' => $count,
            ]);
        }

        $summary = (object) [
            'total_revenue' => $total,
            'total_transactions' => $count,
            'avg_transaction' => $count > 0 ? $total / $count : 0,
            'days_with_data' => $byDate->count(),
        ];

        return view('admin.reports.revenue', compact('summary', 'byType', 'bySource', 'byDate'));
    }

    /**
     * Revenue source query.
     *
     * Primary: completed orders (covers both cash and online-paid orders — cash
     * orders never trigger a webhook so payment_status stays 'pending' even after
     * delivery; using status = 'completed' is the correct signal).
     *
     * Fallback: payments table (legacy / online-only environments).
     *
     * @return array{0: Builder, 1: string} [query, 'orders'|'payments']
     */
    private function revenueSource(?\Carbon\Carbon $from = null, ?\Carbon\Carbon $to = null): array
    {
        // Use completed orders as revenue source — this captures cash orders
        // (which never set payment_status='paid') and online-paid orders alike.
        if (Order::where('status', 'completed')->exists()) {
            $query = Order::where('status', 'completed')
                ->when($from, fn ($q) => $q->where('created_at', '>=', $from))
                ->when($to, fn ($q) => $q->where('created_at', '<=', $to));

            return [$query, 'orders'];
        }

        // Fallback: legacy payments table (prod payments table is typically empty).
        $query = Payment::where('status', 'paid')
            ->when($from || $to, function ($q) use ($from, $to) {
                if ($from && $to) {
                    $q->whereBetween('paid_at', [$from, $to])
                        ->orWhere(fn ($fb) => $fb->whereNull('paid_at')->whereBetween('created_at', [$from, $to]));
                } elseif ($from) {
                    $q->where('paid_at', '>=', $from)
                        ->orWhere(fn ($fb) => $fb->whereNull('paid_at')->where('created_at', '>=', $from));
                } else {
                    $q->where('paid_at', '<=', $to)
                        ->orWhere(fn ($fb) => $fb->whereNull('paid_at')->where('created_at', '<=', $to));
                }
            });

        return [$query, 'payments'];
    }

    private function revenueOf(Builder $query, string $source): float
    {
        $expression = $source === 'orders'
            ? DB::raw('COALESCE(actual_fare, estimated_fare, 0)')
            : DB::raw('amount');

        return (float) (clone $query)->sum($expression);
    }
}
