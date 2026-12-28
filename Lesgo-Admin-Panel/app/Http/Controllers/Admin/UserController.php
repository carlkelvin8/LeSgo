<?php

namespace App\Http\Controllers\Admin;

use App\Http\Controllers\Controller;
use App\Http\Requests\Admin\StoreUserRequest;
use App\Http\Requests\Admin\UpdateUserRequest;
use App\Models\AdminRole;
use App\Models\AuditLog;
use App\Models\DailyReport;
use App\Models\User;
use App\Support\CsvFormatter;
use App\Traits\SearchEscaping;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Hash;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Facades\Storage;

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
        if ($request->input('scope') === 'deleted') {
            $query->onlyTrashed();
        }

        $phoneStatus = $request->input('phone_status');
        if ($phoneStatus === 'missing') {
            $query->where(fn ($q) => $q->whereNull('phone_number')->orWhereRaw("TRIM(phone_number) = ''"));
        } elseif (in_array($phoneStatus, ['verified', 'unverified'], true)) {
            $query->whereNotNull('phone_number')->whereRaw("TRIM(phone_number) <> ''");
            $phoneStatus === 'verified'
                ? $query->whereNotNull('phone_verified_at')
                : $query->whereNull('phone_verified_at');
        }

        if ($request->filled('search')) {
            $search = $this->escapeLikePattern($request->search);
            $query->where(function ($q) use ($search) {
                $q->whereRaw($this->searchLikeSql('name'), ["%{$search}%"])
                    ->orWhereRaw($this->searchLikeSql('email'), ["%{$search}%"])
                    ->orWhereRaw($this->searchLikeSql('phone_number'), ["%{$search}%"]);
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

    public function show(Request $request, User $user)
    {
        $user->load([
            'driverProfile',
            'orders' => function ($q) {
                $q->latest()->take(10);
            },
        ]);

        $identityVerifications = $request->user()->hasAdminPermission('verifications.manage')
            ? $user->documentVerifications()->where('document_type', 'valid_id')->latest()->get()
            : collect();
        $selfie = $identityVerifications->first()?->metadata['selfie_url'] ?? null;
        $selfieUrl = $user->profileImageUrl()
            ?: (is_string($selfie) ? \App\Services\MediaUrlService::publicUrl($selfie) : null);

        return view('admin.users.show', compact('user', 'identityVerifications', 'selfieUrl'));
    }

    public function create()
    {
        return view('admin.users.create', ['adminRoles' => $this->orderedAdminRoles()]);
    }

    public function store(StoreUserRequest $request)
    {
        $validated = $request->validated();

        $permsIgnored = false;

        if ($validated['role'] !== 'admin') {
            $validated['admin_role'] = null;
            $validated['admin_permissions'] = null;
        } else {
            $permissionKeys = array_keys(config('admin.permissions', []));
            $perms = array_values(array_unique(array_intersect($permissionKeys, $validated['admin_permissions'] ?? [])));
            $validated['admin_permissions'] = empty($perms) ? null : $perms;
            if (($validated['admin_role'] ?? null) === 'super_admin') {
                $permsIgnored = ! empty($perms);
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
        app(\App\Services\DashboardService::class)->flushCache();

        return redirect()->to(User::indexUrlForRole($created->role))
            ->with($permsIgnored ? 'warning' : 'success', $permsIgnored
                ? 'User created. Extra permissions were ignored — Super Admin always has full access.'
                : 'User created successfully.');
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
        $newPassword = $validated['password'] ?? null;
        unset($validated['password']);

        if (filled($newPassword) && ($user->isAdmin() || $validated['role'] === 'admin')) {
            return back()->withInput($request->except(['password', 'password_confirmation']))->withErrors([
                'password' => 'Use the administrator password recovery flow for admin accounts.',
            ]);
        }

        $passwordChanged = filled($newPassword);
        if ($passwordChanged) {
            $validated['password'] = Hash::make($newPassword);
            if (Schema::hasColumn('users', 'password_changed_at')) {
                $validated['password_changed_at'] = now();
            }
        }

        $permsIgnored = false;

        if ($validated['role'] !== 'admin') {
            $validated['admin_role'] = null;
            $validated['admin_permissions'] = null;
        } else {
            // Unchecked checkboxes are absent from the request — always resolve from raw input
            // so clearing all extra permissions actually stores null instead of keeping old values
            $rawPerms = $request->input('admin_permissions');
            if (! is_array($rawPerms)) {
                $rawPerms = [];
            }
            $permissionKeys = array_keys(config('admin.permissions', []));
            $perms = array_values(array_unique(array_intersect($permissionKeys, $rawPerms)));
            $validated['admin_permissions'] = empty($perms) ? null : $perms;
            // Super admin always has '*' – don't store extra perms that confuse hasAdminPermission
            if (($validated['admin_role'] ?? $user->admin_role) === 'super_admin') {
                $permsIgnored = ! empty($perms);
                $validated['admin_permissions'] = null;
            }
        }

        // Handle cropped base64 (Cropper.js) — precedence over file
        $croppedStored = null;
        if ($request->filled('cropped_profile_picture') && str_starts_with($request->input('cropped_profile_picture'), 'data:image')) {
            if ($user->profile_picture) {
                try {
                    Storage::disk(config('filesystems.default') === 's3' ? 's3' : 'public')->delete($user->profile_picture);
                } catch (\Throwable $e) {
                }
            }
            $croppedStored = $this->storeCroppedImage($request->input('cropped_profile_picture'));
        }
        if ($croppedStored) {
            $validated['profile_picture'] = $croppedStored;
        } elseif ($request->hasFile('profile_picture')) {
            if ($user->profile_picture) {
                try {
                    Storage::disk(config('filesystems.default') === 's3' ? 's3' : 'public')->delete($user->profile_picture);
                } catch (\Throwable $e) {
                }
            }
            $validated['profile_picture'] = $request->file('profile_picture')->store('profile-pictures', config('filesystems.default') === 's3' ? 's3' : 'public');
        } elseif ($request->boolean('remove_profile_picture')) {
            if ($user->profile_picture) {
                try {
                    Storage::disk(config('filesystems.default') === 's3' ? 's3' : 'public')->delete($user->profile_picture);
                } catch (\Throwable $e) {
                }
            }
            $validated['profile_picture'] = null;
        } else {
            unset($validated['profile_picture']);
        }
        unset($validated['remove_profile_picture'], $validated['cropped_profile_picture']);

        if ($user->is($request->user()) && ($validated['role'] !== 'admin' || ! $request->boolean('is_active'))) {
            return back()->withInput($request->except(['password', 'password_confirmation']))
                ->withErrors(['role' => 'You cannot remove your own admin access or deactivate your own account.']);
        }

        if ($this->wouldRemoveLastSuperAdmin($user, $validated['role'], $validated['admin_role'], $request->boolean('is_active'))) {
            return back()->withInput($request->except(['password', 'password_confirmation']))
                ->withErrors(['admin_role' => 'At least one active super administrator must remain.']);
        }

        $oldPerms = $user->admin_permissions;
        $user->fill($validated);
        if ($user->isDirty('phone_number')) {
            $user->phone_verified_at = null;
        }
        $user->save();
        app(\App\Services\DashboardService::class)->flushCache();

        if ($passwordChanged) {
            $user->forceFill(['remember_token' => null])->save();

            if (Schema::hasTable('personal_access_tokens')) {
                DB::table('personal_access_tokens')
                    ->where('tokenable_type', User::class)
                    ->where('tokenable_id', $user->id)
                    ->delete();
            }

            if (Schema::hasTable('refresh_tokens')) {
                DB::table('refresh_tokens')
                    ->where('user_id', $user->id)
                    ->whereNull('revoked_at')
                    ->update(['revoked_at' => now()]);
            }

            if (Schema::hasTable('sessions') && Schema::hasColumn('sessions', 'user_id')) {
                DB::table('sessions')->where('user_id', $user->id)->delete();
            }
        }

        // Audit max level
        try {
            if (($oldPerms ?? null) !== ($validated['admin_permissions'] ?? null) || ($user->wasChanged('admin_role'))) {
                AuditLog::create([
                    'user_id' => $request->user()?->id,
                    'action' => 'update_user_permissions',
                    'auditable_type' => User::class,
                    'auditable_id' => $user->id,
                    'old_values' => ['admin_role' => $user->getOriginal('admin_role'), 'admin_permissions' => $oldPerms],
                    'new_values' => ['admin_role' => $validated['admin_role'] ?? null, 'admin_permissions' => $validated['admin_permissions'] ?? null],
                    'ip_address' => $request->ip(),
                    'user_agent' => $request->userAgent(),
                ]);
            }
        } catch (\Throwable $e) {
        }

        return redirect()->route('admin.users.show', $user)
            ->with($permsIgnored ? 'warning' : 'success', $permsIgnored
                ? 'Extra permissions were ignored — Super Admin always has full access.'
                : 'User updated successfully.');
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

        DB::transaction(function () use ($users, &$deleted, &$skipped) {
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
            'Content-Disposition' => 'attachment; filename="'.($tab === 'customers' ? 'users' : $tab).'_export_' . now(DailyReport::TIMEZONE)->format('Y-m-d_His') . '.csv"',
            'Cache-Control' => 'no-cache, no-store, must-revalidate',
        ];

        $callback = function () use ($query) {
            $file = fopen('php://output', 'w');
            fputcsv($file, ['ID', 'Name', 'Email', 'Phone', 'Role', 'Admin Role', 'Status', 'Joined']);

            $query->chunk(500, function ($users) use ($file) {
                foreach ($users as $user) {
                    fputcsv($file, [
                        $user->id,
                        CsvFormatter::cell($user->name),
                        CsvFormatter::cell($user->email),
                        CsvFormatter::cell($user->phone_number ?? ''),
                        CsvFormatter::cell($user->role),
                        CsvFormatter::cell($user->admin_role ?? ''),
                        $user->is_active ? 'Active' : 'Inactive',
                        $user->created_at->inPhilippineTime()->format('Y-m-d H:i:s'),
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
            if (count($parts) !== 2) {
                return null;
            }
            $meta = $parts[0];
            $base64 = $parts[1];
            $ext = str_contains($meta, 'png') ? 'png' : (str_contains($meta, 'webp') ? 'webp' : 'jpg');
            $data = base64_decode($base64, true);
            if (! $data) {
                return null;
            }
            $filename = 'profile-pictures/cropped_'.uniqid().'.'.$ext;
            Storage::disk(config('filesystems.default') === 's3' ? 's3' : 'public')->put($filename, $data);

            return $filename;
        } catch (\Throwable $e) {
            return null;
        }
    }
}
