<?php

declare(strict_types=1);

namespace App\Http\Requests\Admin;

use Illuminate\Foundation\Http\FormRequest;

class UpdateOrderStatusRequest extends FormRequest
{
    public function authorize(): bool
    {
        return true;
    }

    public function rules(): array
    {
        return [
            'status' => ['required', \Illuminate\Validation\Rule::in(array_keys(\App\Models\Order::STATUS_LABELS))],
            'cancel_reason' => 'required_if:status,cancelled|nullable|string|max:1000',
        ];
    }
}
