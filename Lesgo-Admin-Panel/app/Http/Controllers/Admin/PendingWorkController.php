<?php

namespace App\Http\Controllers\Admin;

use App\Http\Controllers\Controller;
use App\Services\PendingWorkService;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;

class PendingWorkController extends Controller
{
    public function __invoke(Request $request, PendingWorkService $pendingWork): JsonResponse
    {
        return response()->json($pendingWork->summary($request->user()))
            ->header('Cache-Control', 'no-store');
    }
}
