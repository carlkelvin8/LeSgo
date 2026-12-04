<?php

namespace App\Http\Controllers\Admin;

use App\Http\Controllers\Controller;
use App\Http\Requests\Admin\StoreUserRequest;
use App\Http\Requests\Admin\UpdateUserRequest;
use App\Models\AdminRole;
use App\Models\User;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Hash;
use Illuminate\Support\Facades\Http;
use Illuminate\Support\Facades\Log;
use Illuminate\Support\Facades\Storage;
use App\Traits\SearchEscaping;
use Illuminate\Validation\Rule;

class UserController extends Controller
{
    use SearchEscaping;

    private const SORTS = ['newest', 'oldest', 'name_asc', 'name_desc'];

    public function index(Request $request)
    {
        $tab = $this->activeTab($request);
        $sort = $this->activeSort($request);
        $counts = User::countsByTab($this->searchedQuery($request));

        $query = $this->tabQuery($request, $tab);
        if ($tab === 'merchants') {
            $query->with(['partner', 'staffMemberships.partner']);
        }

        $users = $this->applySort($query, $sort)->paginate(20)->withQueryString();

        return view('admin.users.index', compact('users', 'tab', 'sort', 'counts'));
    }

    /** Old links used ?role=, so a role picks its tab. Customers are the default. */
    private function activeTab(Request $request): string
    {
        $tab = $request->string('tab')->toString();
        if ($tab === 'all' || array_key_exists($tab, User::TAB_ROLES)) {
            return $tab;
        }

        return $request->filled('role') ? User::tabForRole($request->string('role')->toString()) : 'customers';
    }

    private function activeSort(Request $request): string
    {
        $sort = $request->string('sort')->toString();

        return in_array($sort, self::SORTS, true) ? $sort : 'newest';
    }

    /** Search and status filters, shared by every tab and its count. */
    private function searchedQuery(Request $request)
    {
        $query = User::query();

        if ($request->filled('search')) {
            $term = '%'.mb_strtolower($this->escapeLikePattern($request->search)).'%';
            $query->where(function ($q) use ($term) {
                $q->whereRaw('LOWER(name) LIKE ?', [$term])
                    ->orWhereRaw('LOWER(email) LIKE ?', [$term])
                    ->orWhereRaw('LOWER(phone_number) LIKE ?', [$term]);
            });
        }

        if ($request->filled('status')) {
            $query->where('is_active', $request->status === 'active');
        }

        return $query;
    }

    private function tabQuery(Request $request, string $tab)
    {
        $query = $this->searchedQuery($request);

        if ($tab !== 'all') {
            $query->whereIn('role', User::TAB_ROLES[$tab]);
        }

        if ($tab === 'merchants' && in_array($request->type, ['owner', 'staff'], true)) {
            $query->where('role', $request->type === 'staff' ? '=' : '!=', 'partner_staff');
        }

        return $query;
    }

    private function applySort($query, string $sort)
    {
        match ($sort) {
            'oldest' => $query->orderBy('created_at')->orderBy('id'),
            'name_asc' => $query->orderByRaw('LOWER(name) ASC')->orderBy('id'),
            'name_desc' => $query->orderByRaw('LOWER(name) DESC')->orderByDesc('id'),
            default => $query->orderByDesc('created_at')->orderByDesc('id'),
        };

        return $query;
    }

    public function show(User $user)
    {
        $user->load(['driverProfile', 'orders' => function ($q) {
            $q->latest()->take(10);
        }]);

        return view('admin.users.show', compact('user'));
    }

    public function sendPasswordResetOtp(User $user)
    {
        if ($user->isAdmin()) {
            return back()->withErrors(['password_reset' => 'Admin accounts must use the admin password recovery flow.']);
        }

        if (! filled($user->email)) {
            return back()->withErrors(['password_reset' => 'This account does not have an email address for password recovery.']);
        }

        $apiBaseUrl = rtrim((string) config('services.lesgo_api.base_url'), '/');
        if ($apiBaseUrl === '') {
            return back()->withErrors(['password_reset' => 'Password reset is not configured. Set LESGO_API_BASE_URL to the API for this environment.']);
        }

        try {
            $response = Http::acceptJson()
                ->asJson()
                ->connectTimeout(5)
                ->timeout(15)
                ->post($apiBaseUrl.'/v1/auth/forgot-password/send-otp', [
                    'email' => $user->email,
                ]);
        } catch (\Throwable $exception) {
            Log::warning('Admin-triggered password reset OTP request failed.', [
                'target_user_id' => $user->id,
                'admin_user_id' => request()->user()?->id,
                'exception' => $exception::class,
            ]);

            return back()->withErrors(['password_reset' => 'Could not contact the password recovery service. Please try again later.']);
        }

        if (! $response->successful() || $response->json('success') !== true) {
            Log::warning('Admin-triggered password reset OTP was rejected by the API.', [
                'target_user_id' => $user->id,
                'admin_user_id' => request()->user()?->id,
                'status' => $response->status(),
            ]);

            return back()->withErrors(['password_reset' => 'The password recovery service could not send a code right now. Please try again later.']);
        }

        return back()->with('success', 'If this email is registered, a password reset code has been sent to '.$user->email.'.');
    }

    public function create()
    {
        return view('admin.users.create', ['adminRoles' => $this->orderedAdminRoles()]);
    }

    public function store(StoreUserRequest $request)
    {
        $validated = $request->validated();

        if ($validated['role'] !== 'admin') {
            $validated['admin_role'] = null;
            $validated['admin_permissions'] = null;
        } else {
            $permissionKeys = array_keys(config('admin.permissions', []));
            $perms = array_values(array_unique(array_intersect($permissionKeys, $validated['admin_permissions'] ?? [])));
            $validated['admin_permissions'] = empty($perms) ? null : $perms;
            if (($validated['admin_role'] ?? null) === 'super_admin') {
                $validated['admin_permissions'] = null;
            }
        }

        // Handle cropped base64 (from Cropper.js) — takes precedence over file
        $croppedStored = null;
        if ($request->filled('cropped_profile_picture') && str_starts_with($request->input('cropped_profile_picture'), 'data:image')) {
            $croppedStored = $this->storeCroppedImage($request->input('cropped_profile_picture'));
        }
        if ($croppedStored) {
            $validated['profile_picture'] = $croppedStored;
        } elseif ($request->hasFile('profile_picture')) {
            $validated['profile_picture'] = $request->file('profile_picture')->store('profile-pictures', config('filesystems.default') === 's3' ? 's3' : 'public');
        } else {
            unset($validated['profile_picture']);
        }
        unset($validated['remove_profile_picture'], $validated['cropped_profile_picture']);

        $validated['password'] = Hash::make($validated['password']);
        $validated['is_active'] = true;

        $created = User::create($validated);

        return redirect()->to(User::indexUrlForRole($created->role))
            ->with('success', 'User created successfully.');
    }

    public function edit(User $user)
    {
        return view('admin.users.edit', [
            'user' => $user,
            'adminRoles' => $this->orderedAdminRoles(),
        ]);
    }

    public function update(UpdateUserRequest $request, User $user)
    {
        $validated = $request->validated();

        if ($validated['role'] !== 'admin') {
            $validated['admin_role'] = null;
            $validated['admin_permissions'] = null;
        } else {
            // Normalize admin_permissions: only keep valid keys, de-dupe, null if empty
            if (array_key_exists('admin_permissions', $validated)) {
                $permissionKeys = array_keys(config('admin.permissions', []));
                $perms = array_values(array_unique(array_intersect($permissionKeys, $validated['admin_permissions'] ?? [])));
                $validated['admin_permissions'] = empty($perms) ? null : $perms;
            }
            // Super admin always has '*' – don't store extra perms that confuse hasAdminPermission
            if (($validated['admin_role'] ?? $user->admin_role) === 'super_admin') {
                $validated['admin_permissions'] = null;
            }
        }

        // Handle cropped base64 (Cropper.js) — precedence over file
        $croppedStored = null;
        if ($request->filled('cropped_profile_picture') && str_starts_with($request->input('cropped_profile_picture'), 'data:image')) {
            if ($user->profile_picture) {
                try { Storage::disk(config('filesystems.default') === 's3' ? 's3' : 'public')->delete($user->profile_picture); } catch (\Throwable $e) {}
            }
            $croppedStored = $this->storeCroppedImage($request->input('cropped_profile_picture'));
        }
        if ($croppedStored) {
            $validated['profile_picture'] = $croppedStored;
        } elseif ($request->hasFile('profile_picture')) {
            if ($user->profile_picture) {
                try { Storage::disk(config('filesystems.default') === 's3' ? 's3' : 'public')->delete($user->profile_picture); } catch (\Throwable $e) {}
            }
            $validated['profile_picture'] = $request->file('profile_picture')->store('profile-pictures', config('filesystems.default') === 's3' ? 's3' : 'public');
        } elseif ($request->boolean('remove_profile_picture')) {
            if ($user->profile_picture) {
                try { Storage::disk(config('filesystems.default') === 's3' ? 's3' : 'public')->delete($user->profile_picture); } catch (\Throwable $e) {}
            }
            $validated['profile_picture'] = null;
        } else {
            unset($validated['profile_picture']);
        }
        unset($validated['remove_profile_picture'], $validated['cropped_profile_picture']);

        if ($user->is($request->user()) && ($validated['role'] !== 'admin' || ! $request->boolean('is_active'))) {
            return back()->withInput()->withErrors(['role' => 'You cannot remove your own admin access or deactivate your own account.']);
        }

        if ($this->wouldRemoveLastSuperAdmin($user, $validated['role'], $validated['admin_role'], $request->boolean('is_active'))) {
            return back()->withInput()->withErrors(['admin_role' => 'At least one active super administrator must remain.']);
        }

        $oldPerms = $user->admin_permissions;
        // A new number has not been verified by anyone yet.
        if (array_key_exists('phone_number', $validated)
            && trim((string) $validated['phone_number']) !== trim((string) $user->phone_number)) {
            $user->phone_verified_at = null;
        }
        $user->update($validated);

        // Audit max level
        try {
            if (($oldPerms ?? null) !== ($validated['admin_permissions'] ?? null) || ($user->wasChanged('admin_role'))) {
                \App\Models\AuditLog::create([
                    'user_id' => $request->user()?->id,
                    'action' => 'update_user_permissions',
                    'resource_type' => User::class,
                    'resource_id' => $user->id,
                    'old_values' => ['admin_role' => $user->getOriginal('admin_role'), 'admin_permissions' => $oldPerms],
                    'new_values' => ['admin_role' => $validated['admin_role'] ?? null, 'admin_permissions' => $validated['admin_permissions'] ?? null],
                    'ip_address' => $request->ip(),
                    'user_agent' => $request->userAgent(),
                    'occurred_at' => now(),
                ]);
            }
        } catch (\Throwable $e) {}

        return redirect()->route('admin.users.show', $user)
            ->with('success', 'User updated successfully.');
    }

    /**
     * Mark the user's current phone number as verified, e.g. after an admin
     * confirmed it by calling the user. Recorded in the audit log.
     */
    public function verifyPhone(Request $request, User $user)
    {
        if (trim((string) $user->phone_number) === '') {
            return back()->withErrors(['user' => 'This user has no phone number to verify.']);
        }

        if ($user->phone_verified_at) {
            return back()->with('success', 'Phone number is already verified.');
        }

        $user->forceFill(['phone_verified_at' => now()])->save();

        try {
            \App\Models\AuditLog::create([
                'user_id' => $request->user()?->id,
                'action' => 'verify_phone',
                'event_type' => 'phone_verified_by_admin',
                'event_category' => 'data_modification',
                'resource_type' => User::class,
                'resource_id' => $user->id,
                'old_values' => ['phone_verified_at' => null],
                'new_values' => ['phone_number' => $user->phone_number, 'phone_verified_at' => $user->phone_verified_at?->toIso8601String()],
                'ip_address' => $request->ip(),
                'user_agent' => $request->userAgent(),
                'occurred_at' => now(),
            ]);
        } catch (\Throwable $e) {
        }

        return back()->with('success', 'Phone number marked as verified.');
    }

    public function toggleStatus(User $user)
    {
        if ($user->is(auth()->user()) && $user->is_active) {
            return back()->withErrors(['user' => 'You cannot deactivate your own admin account.']);
        }

        if ($user->is_active && $this->wouldRemoveLastSuperAdmin($user, $user->role, $user->admin_role, false)) {
            return back()->withErrors(['user' => 'The last active super administrator cannot be deactivated.']);
        }

        $newStatus = ! $user->is_active;
        $user->update([
            'is_active' => $newStatus,
            'deactivated_at' => $newStatus ? null : now(),
        ]);

        $status = $user->is_active ? 'activated' : 'deactivated';

        return redirect()->back()->with('success', "User {$status} successfully.");
    }

    public function destroy(User $user)
    {
        if ($user->is(auth()->user())) {
            return back()->withErrors(['user' => 'You cannot delete your own admin account.']);
        }

        if ($this->wouldRemoveLastSuperAdmin($user, $user->role, $user->admin_role, false)) {
            return back()->withErrors(['user' => 'The last active super administrator cannot be deleted.']);
        }

        $user->delete();

        return redirect()->to(User::indexUrlForRole($user->role))
            ->with('success', 'User deleted successfully.');
    }

    public function bulkDestroy(Request $request)
    {
        $validated = $request->validate([
            'ids' => ['required', 'array', 'min:1', 'max:100'],
            'ids.*' => ['integer', 'distinct', 'exists:users,id'],
        ]);

        $users = User::query()->whereIn('id', $validated['ids'])->get();
        $deleted = 0;
        $skipped = 0;

        \Illuminate\Support\Facades\DB::transaction(function () use ($users, &$deleted, &$skipped) {
            foreach ($users as $user) {
                // Bulk deletion is intentionally limited to non-admin accounts.
                if ($user->isAdmin() || $user->is(auth()->user())) {
                    $skipped++;
                    continue;
                }

                $user->delete();
                $deleted++;
            }
        });

        $message = "{$deleted} user(s) deleted.";
        if ($skipped > 0) {
            $message .= " {$skipped} protected admin account(s) skipped.";
        }

        return back()->with('success', $message);
    }

    public function export(Request $request)
    {
        $tab = $this->activeTab($request);
        $query = $this->applySort($this->tabQuery($request, $tab), $this->activeSort($request));

        $headers = [
            'Content-Type' => 'text/csv',
            'Content-Disposition' => 'attachment; filename="'.($tab === 'customers' ? 'users' : $tab).'_export_' . now()->format('Y-m-d_His') . '.csv"',
            'Cache-Control' => 'no-cache, no-store, must-revalidate',
        ];

        $callback = function () use ($query) {
            $file = fopen('php://output', 'w');
            fputcsv($file, ['ID', 'Name', 'Email', 'Phone', 'Role', 'Admin Role', 'Status', 'Joined']);

            $query->chunk(500, function ($users) use ($file) {
                foreach ($users as $user) {
                    fputcsv($file, [
                        $user->id,
                        $user->name,
                        $user->email,
                        $user->phone_number ?? '',
                        $user->role,
                        $user->admin_role ?? '',
                        $user->is_active ? 'Active' : 'Inactive',
                        $user->created_at->format('Y-m-d H:i:s'),
                    ]);
                }
            });

            fclose($file);
        };

        return response()->stream($callback, 200, $headers);
    }

    private function wouldRemoveLastSuperAdmin(User $user, string $role, ?string $adminRole, bool $isActive): bool
    {
        if (! $user->isAdmin() || ! $user->isSuperAdmin() || ! $user->is_active) {
            return false;
        }

        if ($role === 'admin' && ($adminRole ?: 'super_admin') === 'super_admin' && $isActive) {
            return false;
        }

        return User::query()
            ->where('role', 'admin')
            ->where('is_active', true)
            ->where(function ($query) {
                $query->where('admin_role', 'super_admin')->orWhereNull('admin_role');
            })
            ->count() <= 1;
    }

    private function orderedAdminRoles()
    {
        $order = array_flip(array_keys(config('admin.roles', [])));

        return AdminRole::definitions()
            ->sortBy(fn (AdminRole $role) => $order[$role->getKey()] ?? PHP_INT_MAX)
            ->values();
    }

    private function storeCroppedImage(string $dataUrl): ?string
    {
        try {
            // data:image/jpeg;base64,...
            $parts = explode(',', $dataUrl, 2);
            if (count($parts) !== 2) return null;
            $meta = $parts[0];
            $base64 = $parts[1];
            $ext = str_contains($meta, 'png') ? 'png' : (str_contains($meta, 'webp') ? 'webp' : 'jpg');
            $data = base64_decode($base64, true);
            if (!$data) return null;
            $filename = 'profile-pictures/cropped_' . uniqid() . '.' . $ext;
            Storage::disk(config('filesystems.default') === 's3' ? 's3' : 'public')->put($filename, $data);
            return $filename;
        } catch (\Throwable $e) {
            return null;
        }
    }
}
