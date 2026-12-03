[CmdletBinding()]
param(
    [string]$DeviceId,
    [ValidateSet('both', 'customer', 'rider')]
    [string]$App = 'both',
    [switch]$IncludeSeededCustomerLogin,
    [string]$ApiBaseUrl
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot

if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    throw 'Flutter is not on PATH. Install Flutter or open a shell with Flutter configured.'
}

$adbCommand = Get-Command adb -ErrorAction SilentlyContinue
$adbPath = if ($adbCommand) { $adbCommand.Source } else { $null }
if (-not $adbPath) {
    $sdkRoots = @($env:ANDROID_SDK_ROOT, $env:ANDROID_HOME) |
        Where-Object { $_ }
    $sdkRoots += Join-Path $env:LOCALAPPDATA 'Android\Sdk'
    $adbPath = $sdkRoots |
        ForEach-Object { Join-Path $_ 'platform-tools\adb.exe' } |
        Where-Object { Test-Path -LiteralPath $_ } |
        Select-Object -First 1
}
if (-not $adbPath) {
    throw 'Android Debug Bridge (adb) was not found. Install Android platform-tools or set ANDROID_SDK_ROOT.'
}

$devicesJson = & flutter devices --machine
if ($LASTEXITCODE -ne 0) {
    throw 'Could not list Flutter devices.'
}
$devices = @($devicesJson | ConvertFrom-Json)
$androidDevices = @($devices | Where-Object {
    $_.isSupported -and $_.targetPlatform -like 'android-*'
})

if (-not $DeviceId) {
    $emulatorStorage = foreach ($candidate in ($androidDevices | Where-Object emulator)) {
        $dataLine = & $adbPath -s $candidate.id shell df -k /data |
            Select-Object -Last 1
        $columns = ([string]$dataLine).Trim() -split '\s+'
        $availableKb = 0L
        if ($columns.Length -ge 4) {
            [void][long]::TryParse($columns[3], [ref]$availableKb)
        }
        [pscustomobject]@{
            Device = $candidate
            AvailableKb = $availableKb
        }
    }
    $selectedDevice = $emulatorStorage |
        Where-Object { $_.AvailableKb -ge 1572864 } |
        Sort-Object AvailableKb -Descending |
        Select-Object -First 1
    if (-not $selectedDevice) {
        throw 'No connected Android emulator has at least 1.5 GiB free. Free emulator storage or pass -DeviceId <id>.'
    }
    $DeviceId = $selectedDevice.Device.id
}

if (-not ($androidDevices | Where-Object id -eq $DeviceId)) {
    $available = ($androidDevices | ForEach-Object id) -join ', '
    throw "Device '$DeviceId' is not a connected Android device. Available: $available"
}

$apiPort = $null
if ($IncludeSeededCustomerLogin) {
    if ($App -notin @('both', 'customer')) {
        throw '-IncludeSeededCustomerLogin requires -App customer or -App both.'
    }
    if (-not $ApiBaseUrl -or $ApiBaseUrl -notmatch '^http://(?:127\.0\.0\.1|localhost):(?<port>\d+)/api/?$') {
        throw '-IncludeSeededCustomerLogin requires -ApiBaseUrl http://127.0.0.1:<port>/api (the isolated local API using the seeded test DB).'
    }
    $apiPort = $Matches.port
    & $adbPath -s $DeviceId reverse "tcp:$apiPort" "tcp:$apiPort"
    if ($LASTEXITCODE -ne 0) {
        throw "Could not forward local API port $apiPort to $DeviceId."
    }
}

$targets = @()
if ($App -in @('both', 'customer')) {
    $targets += @{
        Name = 'customer'
        Directory = 'FRONTEND'
        Package = 'com.lesgo_customer'
    }
}
if ($App -in @('both', 'rider')) {
    $targets += @{
        Name = 'rider'
        Directory = 'RIDERSIDE'
        Package = 'com.lesgo.rider'
    }
}

foreach ($target in $targets) {
    $workingDirectory = Join-Path $repoRoot $target.Directory
    $testPath = 'integration_test/app_launch_smoke_test.dart'
    Write-Host "Running $($target.Name) emulator smoke test on $DeviceId..."

    Push-Location $workingDirectory
    try {
        & flutter build apk --debug --no-pub
        if ($LASTEXITCODE -ne 0) {
            throw "$($target.Name) debug APK build failed with exit code $LASTEXITCODE."
        }

        $apkPath = Join-Path $workingDirectory 'build\app\outputs\flutter-apk\app-debug.apk'
        & $adbPath -s $DeviceId install -r $apkPath
        if ($LASTEXITCODE -ne 0) {
            throw "Could not install the $($target.Name) debug APK on $DeviceId."
        }

        $apiLevelText = & $adbPath -s $DeviceId shell getprop ro.build.version.sdk
        $apiLevel = 0
        [void][int]::TryParse(($apiLevelText | Out-String).Trim(), [ref]$apiLevel)
        if ($apiLevel -ge 33) {
            & $adbPath -s $DeviceId shell pm grant $target.Package android.permission.POST_NOTIFICATIONS
            if ($LASTEXITCODE -ne 0) {
                throw "Could not grant notification permission to $($target.Package)."
            }
        }

        & flutter test --no-pub --device-id $DeviceId $testPath 2>&1 |
          ForEach-Object {
            $safeLine = [regex]::Replace(
                [string]$_,
                '(?i)(FCM token:\s*)\S+',
                '$1[redacted]'
            )
            Write-Host $safeLine
        }
        $testExitCode = $LASTEXITCODE
    }
    finally {
        Pop-Location
    }

    if ($testExitCode -ne 0) {
        throw "$($target.Name) emulator smoke test failed with exit code $testExitCode."
    }

    if ($target.Name -eq 'customer' -and $IncludeSeededCustomerLogin) {
        Write-Host "Running seeded customer login test against local API port $apiPort..."
        Push-Location $workingDirectory
        try {
            & flutter test --no-pub --device-id $DeviceId `
                integration_test/seeded_customer_login_test.dart `
                "--dart-define=API_BASE_URL=$ApiBaseUrl"
            $testExitCode = $LASTEXITCODE
        }
        finally {
            Pop-Location
        }
        if ($testExitCode -ne 0) {
            throw "Seeded customer login emulator test failed with exit code $testExitCode."
        }
    }
}

if ($IncludeSeededCustomerLogin) {
    Write-Host 'All selected emulator smoke and seeded customer login tests passed.'
} else {
    Write-Host 'All selected emulator smoke tests passed.'
}
