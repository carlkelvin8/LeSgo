<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Factories\HasFactory;
use Illuminate\Database\Eloquent\SoftDeletes;
use Illuminate\Foundation\Auth\User as Authenticatable;
use Illuminate\Notifications\Notifiable;
use App\Notifications\AdminResetPasswordNotification;
use App\Services\MediaUrlService;

class User extends Authenticatable
{
    use HasFactory, Notifiable, SoftDeletes;

    protected $fillable = [
        'name',
        'email',
        'phone_number',
        'role',
        'admin_role',
        'admin_permissions',
        'is_active',
        'password',
        'profile_picture',
        'profile_photo_url',
        'fcm_token',
        'google_id',
        'deactivated_at',
        'password_changed_at',
    ];

    protected $hidden = [
        'password',
        'remember_token',
    ];

    protected function casts(): array
    {
        return [
            'email_verified_at' => 'datetime',
            'password' => 'hashed',
            'is_active' => 'boolean',
            'deactivated_at' => 'datetime',
            'admin_permissions' => 'array',
            'password_changed_at' => 'datetime',
        ];
    }

    /** Which account roles each tab of the Users page lists. */
    public const TAB_ROLES = [
        'customers' => ['customer'],
        'merchants' => ['partner_admin', 'partner', 'merchant', 'partner_staff'],
        'drivers' => ['driver'],
        'admins' => ['admin'],
    ];

    public const ROLE_LABELS = [
        'customer' => 'Customer',
        'driver' => 'Driver',
        'partner_admin' => 'Merchant',
        'partner' => 'Merchant',
        'merchant' => 'Merchant',
        'partner_staff' => 'Merchant staff',
        'admin' => 'Admin',
    ];

    public static function tabForRole(?string $role): string
    {
        foreach (self::TAB_ROLES as $tab => $roles) {
            if (in_array($role, $roles, true)) {
                return $tab;
            }
        }

        return 'all';
    }

    /** The Users page URL listing accounts of this role; customers are the default tab. */
    public static function indexUrlForRole(?string $role): string
    {
        $tab = self::tabForRole($role);

        return route('admin.users.index', $tab === 'customers' ? [] : ['tab' => $tab]);
    }

    /** @return array<string, int> number of accounts per tab for the given query */
    public static function countsByTab($query): array
    {
        $byRole = $query->toBase()->selectRaw('role, COUNT(*) as total')->groupBy('role')->pluck('total', 'role');
        $counts = ['all' => (int) $byRole->sum()];
        foreach (self::TAB_ROLES as $tab => $roles) {
            $counts[$tab] = (int) $byRole->only($roles)->sum();
        }

        return $counts;
    }

    public function roleLabel(): string
    {
        return self::ROLE_LABELS[$this->role] ?? ucfirst(str_replace('_', ' ', (string) $this->role));
    }

    public function staffMemberships()
    {
        return $this->hasMany(PartnerStaff::class);
    }

    public function driverProfile()
    {
        return $this->hasOne(DriverProfile::class);
    }

    public function orders()
    {
        return $this->hasMany(Order::class, 'customer_id');
    }

    public function partner()
    {
        return $this->hasOne(Partner::class);
    }

    public function twoFactorAuth()
    {
        return $this->hasOne(TwoFactorAuth::class);
    }

    public function documentVerifications()
    {
        return $this->hasMany(DocumentVerification::class);
    }

    public function profileImageUrl(): ?string
    {
        foreach (['profile_picture', 'profile_photo_url'] as $field) {
            $value = $this->getRawOriginal($field);

            if (! empty($value)) {
                return MediaUrlService::publicUrl($value);
            }
        }

        return null;
    }

    public function isAdmin(): bool
    {
        return $this->role === 'admin';
    }

    public function effectiveAdminRole(): ?string
    {
        if (! $this->isAdmin()) {
            return null;
        }

        $role = trim((string) ($this->admin_role ?: 'super_admin'));

        return str_replace(['-', ' '], '_', strtolower($role));
    }

    public function adminRoleLabel(): string
    {
        $role = $this->effectiveAdminRole();

        return AdminRole::definition($role)?->label
            ?? config("admin.roles.{$role}.label", 'Administrator');
    }

    public function isSuperAdmin(): bool
    {
        return $this->effectiveAdminRole() === 'super_admin';
    }

    public function hasAdminPermission(string $permission): bool
    {
        if (! $this->isAdmin() || ! $this->is_active) {
            return false;
        }

        if ($this->isSuperAdmin()) {
            return true;
        }

        $role = $this->effectiveAdminRole();
        $rolePermissions = AdminRole::definition($role)?->permissions
            ?? config("admin.roles.{$role}.permissions", []);
        $permissions = array_unique([...$rolePermissions, ...($this->admin_permissions ?? [])]);

        return in_array('*', $permissions, true) || in_array($permission, $permissions, true);
    }

    public function sendPasswordResetNotification($token): void
    {
        $this->notify(new AdminResetPasswordNotification($token));
    }
}
