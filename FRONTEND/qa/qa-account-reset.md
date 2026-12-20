# Isolated QA account: owner password entry

Only use this in Laravel Cloud → `lesgo-api` → `feature-auth` → Commands → Open
console. The command refuses to update an account unless its ID, email, name,
and role all match the isolated QA customer created for this session.

1. Copy the entire command below into the Cloud terminal and press Enter.
2. Enter a new temporary QA password, then enter it again to confirm. The
   password is hidden and is not printed or sent to this chat.
3. Sign in on the simulator with the QA email and your new password. Once Home
   opens, tell the assistant to continue. Do not send the password in chat.

This is a password change: the owner must perform password entry, confirmation,
and submission. The assistant has not executed this command.

```sh
php artisan tinker --execute='$email="qa.customer.20261112.7c4e9f@example.com"; $verify=function($u) use ($email) { if (!$u || $u->id !== 140 || $u->email !== $email || $u->role !== "customer" || $u->name !== "LeSgo QA Customer") { throw new RuntimeException("QA identity mismatch; no changes made"); } }; $verify(App\Models\User::find(140)); $password=Laravel\Prompts\password("New temporary QA password", required: true, validate: fn($value) => strlen($value)<12 ? "Use at least 12 characters" : null); $confirmation=Laravel\Prompts\password("Confirm temporary QA password", required: true); if (!hash_equals($password,$confirmation)) { throw new RuntimeException("Passwords differ; no changes made"); } DB::transaction(function() use ($verify,$password) { $u=App\Models\User::whereKey(140)->lockForUpdate()->first(); $verify($u); $u->password=Illuminate\Support\Facades\Hash::make($password); $u->save(); if (!Illuminate\Support\Facades\Hash::check($password,$u->password)) { throw new RuntimeException("Verification failed; rolled back"); } }); echo "QA password updated. Sign in on the simulator.\n";'
```
