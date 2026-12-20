<?php

/*
|--------------------------------------------------------------------------
| Scheduler catch-up protection
|--------------------------------------------------------------------------
|
| If the scheduler has not been running (e.g. a host config without `schedule:run`), switching it on
| would make every job act on its whole backlog at once: dispatch months-old scheduled orders,
| cancel + refund old orders (possibly already refunded by hand in the gateway dashboard),
| and reassign long-stuck orders.
|
| Merchant renewals are NOT held back: an expired annual fee already blocks the merchant at
| request time (RegistrationFeePayment::isFeeSatisfied), so the renewal job only aligns the stored
| status (hides the store, opens the renewal payment). Holding it back would keep a store visible to
| customers while it cannot accept orders.
|
| Normal operation (records within the window) is unchanged. Records older than the window are left
| untouched and reported by `php artisan lesgo:scheduler-backlog` for a human decision.
|
*/

return [

    // Records older than this are "backlog" and are never acted on automatically.
    'backlog_max_age_hours' => (int) env('SCHEDULER_BACKLOG_MAX_AGE_HOURS', 24),


];
