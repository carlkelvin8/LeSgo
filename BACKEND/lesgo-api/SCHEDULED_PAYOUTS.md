# Rider scheduled payouts

## Behavior

Authenticated, activated riders can GET/PUT `/api/v1/wallets/my/scheduled-payout`.
Schedules are disabled by default. Enabling requires a linked GCash or Maya
account owned by that rider. Recipient details remain in the existing encrypted
linked-account storage; they are not copied into schedules.

Required PUT fields: `enabled` (boolean), `frequency` (`daily`, `weekly`, or
`monthly`), `weekly_day` (1–7, Monday–Sunday), `monthly_day` (1–28), `time`
(`HH:mm`), `threshold` (PHP 10–100,000, up to two decimal places). The
`account_provider` is `gcash` or `maya`, required when enabled. The user is always
taken from authentication. Schedules use Asia/Manila time; due instants are
stored in UTC.

At each occurrence, the worker attempts to withdraw the available wallet
balance, capped at PHP 100,000, if it meets the threshold. It skips restricted or
suspended riders, active deliveries, insufficient balances, active/uncertain
withdrawals and critical anomaly flags. Skips advance to the next occurrence;
missed occurrences are not replayed in a burst after downtime.

The app requires server acknowledgment. A failed load leaves Save disabled and
offers Retry. Failed saves remain on screen with an error. Legacy device-only
settings cannot enable payouts or be reused for another account.

## Deployment prerequisites

These changes are not deployed by tests. Review the migration and deploy the
backend before releasing the updated app:

1. Apply the reviewed migration using the normal production migration process
   (`php artisan migrate --force`). It adds only the `scheduled_payouts` table.
   Existing wallets and withdrawal records are preserved.
2. Verify the deployment runs Laravel's scheduler every minute. The checked-in
   schedule registers `wallets:process-scheduled-payouts` with overlap prevention.
3. Confirm the existing payout gateway, linked-account encryption key and
   withdrawal webhooks are configured. They are shared with manual withdrawals.
4. Deploy the rider app. Existing users remain opted out until they explicitly
   enable automatic payouts and save successfully.

Do not run the payout command manually against production just to check the
deployment: it initiates real withdrawals for opted-in due schedules. Use
authenticated GET checks and the scheduler configuration first. Use a dedicated,
approved account and payment arrangement for a production payout acceptance test.

## Recovery and monitoring

The database locks and advances each due occurrence **before** making a gateway
call. Re-running the worker does not submit that occurrence again. A process
crash can leave `last_result=processing`; these schedules are deliberately
excluded from automatic retries. Alert on prolonged processing states and on
`review_required` results. Investigate the user's withdrawal ledger and gateway
reference before re-enabling processing; never blindly replay a payout.

Gateway timeouts use the existing `verification_required` withdrawal state and
keep funds reserved for reconciliation. A gateway-declared failure reverses the
wallet debit through the existing idempotent reversal service. This is
at-most-once attempt handling, not a guarantee that every due payout completes.
Gateway webhooks and operational reconciliation remain necessary.

`last_run_at`, `last_result` and `last_withdrawal_id` provide the most recent
attempt outcome. API responses expose status without sensitive gateway errors
or recipient details. `submitted` means sent to the provider, not settled.

Disabling a schedule stops future claims; it does not cancel a withdrawal whose
occurrence has already been claimed. The worker's row lock protects against
multiple scheduler processes even if their cache overlap locks are separate.

## Verification

Backend tests use SQLite in memory and mocked gateway calls. They do not
contact production or transfer money. Run the focused tests with:

```text
php vendor/bin/phpunit tests/Feature/ScheduledPayoutTest.php tests/Feature/WalletTest.php tests/Feature/RiderWalletTopUpTest.php tests/Feature/WalletTopUpSecurityTest.php tests/Feature/WalletValidationTest.php
```

The rider app's `test/scheduled_payout_test.dart` covers API error handling and
the settings UI; `integration_test/scheduled_payout_screen_test.dart` runs those
same scenarios on Android with controlled API responses. PostgreSQL locking
under load and real gateway settlement require deployment-environment acceptance
checks; SQLite tests do not establish those properties.
