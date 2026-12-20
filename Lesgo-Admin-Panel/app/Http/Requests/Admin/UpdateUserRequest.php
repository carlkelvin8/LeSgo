<?php

declare(strict_types=1);

namespace App\Http\Requests\Admin;

use Illuminate\Foundation\Http\FormRequest;
use Illuminate\Validation\Rule;

class UpdateUserRequest extends FormRequest
{
    public function authorize(): bool
    {
        return true;
    }

    public function rules(): array
    {
        $permissionKeys = array_keys(config('admin.permissions', []));

        return [
            'name' => 'required|string|max:255',
            'email' => ['required','email', Rule::unique('users','email')->whereNull('deleted_at')->ignore($this->route('user')->id)],
            'phone_number' => 'nullable|string|max:20',
            'password' => 'nullable|string|min:8|confirmed',
            // An account may always keep the role it already has.
            'role' => ['required', Rule::in(array_filter(['customer', 'driver', 'partner', 'partner_admin', 'admin', $this->route('user')?->role]))],
            'admin_role' => ['nullable', 'required_if:role,admin', Rule::in(['super_admin', 'operations', 'finance', 'support'])],
            'admin_permissions' => ['nullable', 'array'],
            'admin_permissions.*' => ['string', 'max:100'],
            'is_active' => 'boolean',
            'profile_picture' => 'nullable|image|mimes:jpg,jpeg,png,webp|max:5120',
            'cropped_profile_picture' => 'nullable|string|max:10000000',
            'remove_profile_picture' => 'nullable|boolean',
        ];
    }
}
