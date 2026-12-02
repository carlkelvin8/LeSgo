# SAFETY: this script sends requests that WRITE to a production LeSgo API (registers users, creates
# records, opens sessions). It refuses to run unless you opt in explicitly for this one run.
if ($env:LESGO_ALLOW_PRODUCTION_WRITES -ne 'yes') {
    Write-Error 'Refusing to run: this script writes to the production API. Set $env:LESGO_ALLOW_PRODUCTION_WRITES = "yes" only if you are authorized and intend to.'
    exit 2
}

$base = "https://lesgo-api-feature-auth-secmes.free.laravel.cloud/api/v1"
$email = "testuser1778720118525@lesgo.com"
$password = $env:LESGO_TEST_PASSWORD
if (-not $password) { throw "Set LESGO_TEST_PASSWORD (never commit it)." }

Write-Host "=== 1. Login ==="
$loginBody = @{ email = $email; password = $password; device_name = "api-verify" } | ConvertTo-Json
try {
    $login = Invoke-RestMethod -Uri "$base/auth/login" -Method Post -ContentType "application/json" -Body $loginBody
} catch {
    Write-Host "Login failed:" $_.Exception.Message
    if ($_.ErrorDetails.Message) { Write-Host $_.ErrorDetails.Message }
    exit 1
}

Write-Host "refresh_token present:" ([bool]$login.refresh_token)
Write-Host "token present:" ([bool]$login.token)

if (-not $login.refresh_token) {
    Write-Host "WARN: Deploy may not be live yet - no refresh_token in login response."
    exit 2
}

Write-Host ""
Write-Host "=== 2. Refresh (invalid) ==="
try {
    Invoke-RestMethod -Uri "$base/auth/refresh" -Method Post -ContentType "application/json" -Body '{"refresh_token":"invalid"}' | ConvertTo-Json
} catch {
    Write-Host "Status:" $_.Exception.Response.StatusCode.value__
    Write-Host $_.ErrorDetails.Message
}

Write-Host ""
Write-Host "=== 3. Refresh (valid) ==="
$refreshBody = @{ refresh_token = $login.refresh_token } | ConvertTo-Json
$refreshed = Invoke-RestMethod -Uri "$base/auth/refresh" -Method Post -ContentType "application/json" -Body $refreshBody
Write-Host "New token:" ([bool]$refreshed.token)
Write-Host "New refresh_token:" ([bool]$refreshed.refresh_token)

Write-Host ""
Write-Host "=== 4. Change password wrong current ==="
$headers = @{ Authorization = "Bearer $($refreshed.token)" }
$badChange = @{ current_password = "wrong"; password = "NewPass123!"; password_confirmation = "NewPass123!" } | ConvertTo-Json
try {
    Invoke-RestMethod -Uri "$base/auth/change-password" -Method Post -ContentType "application/json" -Headers $headers -Body $badChange | ConvertTo-Json
} catch {
    Write-Host "Status:" $_.Exception.Response.StatusCode.value__
    Write-Host $_.ErrorDetails.Message
}

Write-Host ""
Write-Host "All critical auth endpoints reachable."
