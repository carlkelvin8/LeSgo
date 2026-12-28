<?php

namespace App\Http\Requests;

use Illuminate\Validation\Rule;

/** Narrower than the parent on purpose: the panel's secret must not reach payment status or distance. */
class AdminPanelOrderStatusRequest extends UpdateOrderStatusRequest
{
    public function rules(): array
    {
        return [
            'status' => ['required', 'string', Rule::in([
                'pending',
                'driver_arrived_at_pickup',
                'in_progress',
                'picked_up',
                'completed',
                'cancelled',
            ])],
            'cancel_reason' => ['required_if:status,cancelled', 'nullable', 'string', 'max:255'],
        ];
    }
}
