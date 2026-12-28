<?php

namespace App\Http\Controllers\Admin;

use App\Http\Controllers\Controller;
use App\Models\AuditLog;
use App\Models\DailyReport;
use App\Traits\SearchEscaping;
use Illuminate\Http\Request;

class AuditLogController extends Controller
{
    use SearchEscaping;

    public function index(Request $request)
    {
        $query = AuditLog::with('user');

        if ($request->filled('search')) {
            $search = $this->escapeLikePattern($request->search);
            $query->where(function ($q) use ($search) {
                $q->where('action', 'like', "%{$search}%")
                    ->orWhere('description', 'like', "%{$search}%")
                    ->orWhere('resource_type', 'like', "%{$search}%")
                    ->orWhere('ip_address', 'like', "%{$search}%")
                    ->orWhereHas('user', function ($uq) use ($search) {
                        $uq->where('name', 'like', "%{$search}%")
                            ->orWhere('email', 'like', "%{$search}%");
                    });
            });
        }

        if ($request->filled('event_category')) {
            $query->where('event_category', $request->event_category);
        }

        if ($request->filled('risk_level')) {
            $query->where('risk_level', $request->risk_level);
        }

        if ($request->filled('is_suspicious')) {
            $query->where('is_suspicious', $request->is_suspicious === 'yes');
        }

        if ($request->filled('date_from')) {
            $query->where('occurred_at', '>=', DailyReport::dayBounds($request->input('date_from'))[0]);
        }

        if ($request->filled('date_to')) {
            $query->where('occurred_at', '<=', DailyReport::dayBounds($request->input('date_to'))[1]);
        }

        $logs = $query->latest('occurred_at')->orderByDesc('id')->paginate(20)->withQueryString();

        return view('admin.audit-logs.index', compact('logs'));
    }

    public function show(AuditLog $auditLog)
    {
        $auditLog->load('user');

        return view('admin.audit-logs.show', compact('auditLog'));
    }
}
