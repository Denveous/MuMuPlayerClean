#Requires -Version 5.1
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
param(
    [string]$AdbPath,
    [int]$Port,
    [string]$Serial,
    [string[]]$Packages = @(),
    [switch]$RemoveCloner,
    [switch]$BlockTelemetry,
    [switch]$NoKeyboard,
    [switch]$KeepData,
    [switch]$Restore,
    [string]$HostsPath = "$env:SystemRoot\System32\drivers\etc\hosts"
)

$ErrorActionPreference = 'Stop'
$script:Version = '1.0.0'
$script:Marker = '# MuMuPlayerClean telemetry block'
$script:TelemetryDomains = @(
    'mumuglobal.com',
    'api.mumuglobal.com',
    'www.mumuglobal.com',
    'mumu-global.fp.ps.easebar.com',
    'g.fp.ps.netease.com',
    'a11.gdl.easebar.com',
    'event.sc.gearupportal.com'
)
$script:StorePackages = @('com.mumu.store', 'com.netease.mumu.store')
$script:ClonerPackage = 'com.netease.mumu.cloner'
$script:GboardPackage = 'com.google.android.inputmethod.latin'
$script:GboardIme = 'com.google.android.inputmethod.latin/com.android.inputmethod.latin.LatinIME'
$script:SogouPackage = 'com.sohu.inputmethod.sogou.chuizi'
$script:SogouIme = 'com.sohu.inputmethod.sogou.chuizi/com.sohu.inputmethod.sogou.SogouIME'
$script:ProtectedPackages = @(
    'android',
    'com.android.systemui',
    'com.android.settings',
    'com.android.vending',
    'com.google.android.gms',
    'com.google.android.gsf',
    'com.netease.nemu_vapi_android.nemu',
    'com.nemu.oaidmanager',
    'com.nemu.nlp',
    'com.sohu.inputmethod.sogou.chuizi',
    'app.lawnchair'
)

function Write-Status {
    param(
        [ValidateSet('ok', 'skip', 'warn', 'info', 'error')]
        [string]$Level,
        [string]$Message
    )
    $prefix = switch ($Level) {
        'ok' { '[ok]' }
        'skip' { '[skip]' }
        'warn' { '[warn]' }
        'info' { '[info]' }
        'error' { '[error]' }
    }
    Write-Host "$prefix $Message"
}

function Get-AdbPath {
    param([string]$Override)
    if ($Override) {
        if (Test-Path -LiteralPath $Override) { return (Resolve-Path -LiteralPath $Override).Path }
        throw "adb.exe was not found at $Override."
    }
    $proc = Get-Process -Name MuMuNxMain -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($proc -and $proc.Path) {
        $candidate = Join-Path (Split-Path $proc.Path -Parent) 'adb.exe'
        if (Test-Path -LiteralPath $candidate) { return $candidate }
    }
    $command = Get-Command adb.exe -ErrorAction SilentlyContinue
    if ($command) { return $command.Source }
    $roots = @(
        "$env:ProgramFiles\Netease\MuMuPlayer",
        "${env:ProgramFiles(x86)}\Netease\MuMuPlayer",
        "$env:LOCALAPPDATA\Netease\MuMuPlayer"
    )
    foreach ($root in $roots) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        $hit = Get-ChildItem -LiteralPath $root -Filter adb.exe -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($hit) { return $hit.FullName }
    }
    throw 'adb.exe was not found. Pass -AdbPath with the MuMu adb.exe path.'
}

function Test-MuMuDevice {
    param($Adb, [string]$DeviceSerial)
    $marker = (& $Adb -s $DeviceSerial shell 'pm path com.nemu.oaidmanager; pm path com.nemu.nlp; ls /system/priv-app 2>/dev/null' 2>&1) -join "`n"
    return ($marker -match 'package:' -or $marker -match 'nemu-' -or $marker -match 'com\.mumu\.store')
}

function Get-MuMuSerial {
    param($Adb, [int]$RequestedPort, [string]$RequestedSerial)
    if ($RequestedSerial) {
        & $Adb connect $RequestedSerial 2>&1 | Out-Null
        $online = (& $Adb devices) | Where-Object { $_ -match "^$([regex]::Escape($RequestedSerial))\s+device" }
        if (-not $online) { throw "No online ADB device at $RequestedSerial." }
        if (-not (Test-MuMuDevice -Adb $Adb -DeviceSerial $RequestedSerial)) { throw "$RequestedSerial is not a MuMu Android device." }
        return $RequestedSerial
    }
    if ($RequestedPort) { $candidates = @("127.0.0.1:$RequestedPort") }
    else {
        $candidates = @()
        foreach ($candidatePort in 16384, 16416, 16448, 16480, 7555) { $candidates += "127.0.0.1:$candidatePort" }
    }
    foreach ($candidate in $candidates) { & $Adb connect $candidate 2>&1 | Out-Null }
    $devices = (& $Adb devices) | Where-Object { $_ -match '\s+device$' } | ForEach-Object { ($_ -split '\s+')[0] }
    foreach ($device in ($devices | Where-Object { $_ -match '^127\.0\.0\.1:\d+$' })) {
        if (Test-MuMuDevice -Adb $Adb -DeviceSerial $device) { return $device }
    }
    throw 'No MuMu ADB device was found. Start MuMu, enable ADB, or pass -Port or -Serial.'
}

function Test-AdbRoot {
    param($Adb, [string]$DeviceSerial, [switch]$Request)
    if ($Request) {
        & $Adb -s $DeviceSerial root 2>&1 | Out-Null
        Start-Sleep -Seconds 2
        & $Adb -s $DeviceSerial wait-for-device 2>&1 | Out-Null
    }
    return (((& $Adb -s $DeviceSerial shell id) -join '') -match 'uid=0')
}

function Get-PackageState {
    param($Adb, [string]$DeviceSerial, [string]$PackageName)
    $dump = (& $Adb -s $DeviceSerial shell "dumpsys package $PackageName" 2>&1) -join "`n"
    $path = ((& $Adb -s $DeviceSerial shell "pm path $PackageName" 2>&1) -join "`n").Trim()
    $present = $dump -match 'Package \[' -or $path -match 'package:'
    $hidden = $dump -match 'User 0:[^\r\n]*hidden=true'
    $disabled = $dump -match 'User 0:[^\r\n]*enabled=3'
    $installed = $dump -match 'User 0:[^\r\n]*installed=true'
    [pscustomobject]@{
        Package = $PackageName
        Present = $present
        Installed = $installed
        Hidden = $hidden
        Disabled = $disabled
        Path = ($path -replace "`r?`n", '; ')
    }
}

function Get-HiddenPackages {
    param($Adb, [string]$DeviceSerial)
    $allText = (& $Adb -s $DeviceSerial shell 'dumpsys package' 2>&1) -join "`n"
    $visibleText = (& $Adb -s $DeviceSerial shell 'pm list packages' 2>&1) -join "`n"
    $all = [regex]::Matches($allText, '(?m)^\s*Package \[([^\]]+)\]') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
    $visible = [regex]::Matches($visibleText, '(?m)^package:([^\r\n]+)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
    Compare-Object -ReferenceObject $visible -DifferenceObject $all | Where-Object { $_.SideIndicator -eq '=>' } | Select-Object -ExpandProperty InputObject
}

function Get-TargetPackages {
    param($Adb, [string]$DeviceSerial, [string[]]$ExtraPackages, [bool]$IncludeCloner)
    $labels = [ordered]@{}
    foreach ($packageName in $script:StorePackages) {
        if ((Get-PackageState -Adb $Adb -DeviceSerial $DeviceSerial -PackageName $packageName).Present) { $labels[$packageName] = 'MuMu Store' }
    }
    $hidden = Get-HiddenPackages -Adb $Adb -DeviceSerial $DeviceSerial
    foreach ($packageName in $hidden) {
        if ($packageName -match '(?i)^com\.(netease\.)?mumu\.store$' -or $packageName -match '(?i)mumu.*store') { $labels[$packageName] = 'MuMu Store' }
    }
    if ($IncludeCloner -and (Get-PackageState -Adb $Adb -DeviceSerial $DeviceSerial -PackageName $script:ClonerPackage).Present) {
        $labels[$script:ClonerPackage] = 'App Cloner'
    }
    foreach ($packageName in $ExtraPackages) {
        if ($script:ProtectedPackages -contains $packageName) { Write-Status warn "Skipping protected package: $packageName"; continue }
        if ($packageName -eq $script:SogouPackage) { Write-Status warn 'Use the keyboard replacement path for SogouIME.'; continue }
        if ((Get-PackageState -Adb $Adb -DeviceSerial $DeviceSerial -PackageName $packageName).Present) { $labels[$packageName] = $packageName }
        else { Write-Status warn "Package not installed: $packageName" }
    }
    $labels
}

function Remove-TargetPackage {
    param($Adb, [string]$DeviceSerial, [string]$PackageName, [string]$Label, [bool]$Rooted, [bool]$SkipData)
    $before = Get-PackageState -Adb $Adb -DeviceSerial $DeviceSerial -PackageName $PackageName
    if (-not $before.Present) { Write-Status skip "$Label is not installed."; return }
    & $Adb -s $DeviceSerial shell "am force-stop $PackageName" 2>&1 | Out-Null
    if (-not $SkipData) { & $Adb -s $DeviceSerial shell "pm clear --user 0 $PackageName" 2>&1 | Out-Null }
    & $Adb -s $DeviceSerial shell "pm disable-user --user 0 $PackageName" 2>&1 | Out-Null
    if ($Rooted) { & $Adb -s $DeviceSerial shell "pm hide --user 0 $PackageName" 2>&1 | Out-Null }
    if ($Rooted) {
        $pids = ((& $Adb -s $DeviceSerial shell "pidof $PackageName" 2>&1) -join '').Trim()
        if ($pids) { & $Adb -s $DeviceSerial shell "kill -9 $pids" 2>&1 | Out-Null }
    }
    $after = Get-PackageState -Adb $Adb -DeviceSerial $DeviceSerial -PackageName $PackageName
    $state = "disabled=$($after.Disabled) hidden=$($after.Hidden)"
    if (-not $after.Disabled -and -not $after.Hidden) { Write-Status warn "$Label could not be fully disabled ($state)." }
    else { Write-Status ok "$Label is removed from use ($state)." }
    if ($after.Path) { Write-Status info "$Label path: $($after.Path)" }
}

function Set-SafeKeyboard {
    param($Adb, [string]$DeviceSerial, [bool]$Rooted, [bool]$SkipData)
    $gboard = Get-PackageState -Adb $Adb -DeviceSerial $DeviceSerial -PackageName $script:GboardPackage
    $sogou = Get-PackageState -Adb $Adb -DeviceSerial $DeviceSerial -PackageName $script:SogouPackage
    if (-not $gboard.Present) {
        Write-Status warn 'Gboard is not installed. Install it from Play Store, then run this tool again.'
        return
    }
    if (-not $sogou.Present) { Write-Status skip 'SogouIME is not installed.'; return }
    $current = ((& $Adb -s $DeviceSerial shell 'settings get secure default_input_method') -join '').Trim()
    if ($current -ne $script:SogouIme -and $current -ne $script:GboardIme) {
        Write-Status warn "Default IME is $current; SogouIME was left alone."
        return
    }
    & $Adb -s $DeviceSerial shell "ime enable $script:GboardIme" 2>&1 | Out-Null
    & $Adb -s $DeviceSerial shell "ime set $script:GboardIme" 2>&1 | Out-Null
    $selected = ((& $Adb -s $DeviceSerial shell 'settings get secure default_input_method') -join '').Trim()
    if ($selected -ne $script:GboardIme) {
        Write-Status warn "Gboard could not be selected (current: $selected). SogouIME was left alone."
        return
    }
    & $Adb -s $DeviceSerial shell "ime disable $script:SogouIme" 2>&1 | Out-Null
    if (-not $SkipData) { & $Adb -s $DeviceSerial shell "pm clear --user 0 $script:SogouPackage" 2>&1 | Out-Null }
    & $Adb -s $DeviceSerial shell "am force-stop $script:SogouPackage" 2>&1 | Out-Null
    & $Adb -s $DeviceSerial shell "pm disable-user --user 0 $script:SogouPackage" 2>&1 | Out-Null
    if ($Rooted) {
        & $Adb -s $DeviceSerial shell "pm hide --user 0 $script:SogouPackage" 2>&1 | Out-Null
        $pids = ((& $Adb -s $DeviceSerial shell "pidof $script:SogouPackage" 2>&1) -join '').Trim()
        if ($pids) { & $Adb -s $DeviceSerial shell "kill -9 $pids" 2>&1 | Out-Null }
    }
    $after = Get-PackageState -Adb $Adb -DeviceSerial $DeviceSerial -PackageName $script:SogouPackage
    Write-Status ok "Gboard is active. SogouIME disabled=$($after.Disabled) hidden=$($after.Hidden)."
}

function Get-HostsText {
    param([string]$Path)
    Get-Content -Raw -LiteralPath $Path -ErrorAction Stop
}

function Add-TelemetryBlock {
    param([string]$Path, [string[]]$Domains)
    $content = Get-HostsText -Path $Path
    if ($content -match [regex]::Escape($script:Marker)) { Write-Status skip 'MuMu telemetry block is already present.'; return }
    $backup = "$Path.mumuplayer-clean.bak"
    if (-not (Test-Path -LiteralPath $backup)) { Copy-Item -LiteralPath $Path -Destination $backup -ErrorAction SilentlyContinue }
    $block = ($Domains | ForEach-Object { "0.0.0.0 $_" }) -join "`r`n"
    Add-Content -LiteralPath $Path -Value "`r`n$($script:Marker)`r`n$block`r`n" -Encoding ASCII
    Write-Status ok "Blocked $($Domains.Count) MuMu telemetry domains in the Windows hosts file."
}

function Remove-TelemetryBlock {
    param([string]$Path)
    $content = Get-HostsText -Path $Path
    if ($content -notmatch [regex]::Escape($script:Marker)) { Write-Status skip 'MuMu telemetry block is not present.'; return }
    $pattern = '(?ms)^' + [regex]::Escape($script:Marker) + '\r?\n(?:0\.0\.0\.0 [^\r\n]+\r?\n?)+'
    $updated = [regex]::Replace($content, $pattern, '')
    Set-Content -LiteralPath $Path -Value $updated -Encoding ASCII -NoNewline
    Write-Status ok 'Removed the MuMu telemetry block from the Windows hosts file.'
}

function Show-HostExposure {
    $listeners = [System.Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners() |
        Where-Object { $_.Port -in 23573, 24576 -and $_.Address.Equals([System.Net.IPAddress]::Any) }
    if ($listeners) {
        Write-Status warn 'MuMu host gateway is listening on all interfaces (23573/24576). See docs/HOST-HARDENING.md.'
    }
}

function Restore-MuMuChanges {
    param($Adb, [string]$DeviceSerial, [bool]$Rooted, [string[]]$ExtraPackages)
    $restorePackages = @($script:StorePackages + $script:ClonerPackage + $script:SogouPackage + $ExtraPackages) | Select-Object -Unique
    foreach ($packageName in $restorePackages) {
        $state = Get-PackageState -Adb $Adb -DeviceSerial $DeviceSerial -PackageName $packageName
        if (-not $state.Present) { continue }
        if ($Rooted) { & $Adb -s $DeviceSerial shell "pm unhide --user 0 $packageName" 2>&1 | Out-Null }
        & $Adb -s $DeviceSerial shell "pm enable --user 0 $packageName" 2>&1 | Out-Null
        & $Adb -s $DeviceSerial shell "cmd package install-existing --user 0 $packageName" 2>&1 | Out-Null
        Write-Status ok "Restored $packageName."
    }
    $sogou = Get-PackageState -Adb $Adb -DeviceSerial $DeviceSerial -PackageName $script:SogouPackage
    if ($sogou.Present) { & $Adb -s $DeviceSerial shell "ime enable $script:SogouIme" 2>&1 | Out-Null }
    Remove-TelemetryBlock -Path $HostsPath
    Write-Status ok 'Restore complete. Reboot the emulator to apply package changes.'
}

try {
    if ($env:OS -ne 'Windows_NT') { throw 'This tool supports Windows only.' }
    if ($Restore -and $BlockTelemetry) { throw 'Use -Restore or -BlockTelemetry, not both.' }
    $adb = Get-AdbPath -Override $AdbPath
    $serial = Get-MuMuSerial -Adb $adb -RequestedPort $Port -RequestedSerial $Serial
    $rooted = Test-AdbRoot -Adb $adb -DeviceSerial $serial -Request:(-not $WhatIfPreference)
    $model = ((& $adb -s $serial shell getprop ro.product.model) -join '').Trim()
    Write-Host "MuMuPlayerClean $($script:Version)"
    Write-Host "adb: $adb"
    Write-Host "device: $serial model=$model root=$rooted"
    if ($Restore) {
        if ($PSCmdlet.ShouldProcess($serial, 'Restore MuMu packages and hosts block')) { Restore-MuMuChanges -Adb $adb -DeviceSerial $serial -Rooted $rooted -ExtraPackages $Packages }
        Show-HostExposure
        exit 0
    }
    $targets = Get-TargetPackages -Adb $adb -DeviceSerial $serial -ExtraPackages $Packages -IncludeCloner:$RemoveCloner
    if ($targets.Count -eq 0) { Write-Status warn 'No MuMu Store package was detected. The emulator version may not be supported.' }
    foreach ($packageName in $targets.Keys) {
        $label = $targets[$packageName]
        if ($PSCmdlet.ShouldProcess("$label ($packageName)", 'Disable, hide, and clear')) {
            Remove-TargetPackage -Adb $adb -DeviceSerial $serial -PackageName $packageName -Label $label -Rooted $rooted -SkipData:$KeepData
        }
    }
    if (-not $NoKeyboard) {
        if ($PSCmdlet.ShouldProcess('SogouIME', 'Replace with Gboard')) {
            Set-SafeKeyboard -Adb $adb -DeviceSerial $serial -Rooted $rooted -SkipData:$KeepData
        }
    }
    if ($BlockTelemetry) {
        if ($PSCmdlet.ShouldProcess($HostsPath, 'Add MuMu telemetry block')) { Add-TelemetryBlock -Path $HostsPath -Domains $script:TelemetryDomains }
    }
    Show-HostExposure
    Write-Status ok 'Done. Run with -WhatIf to preview or -Restore to undo package changes.'
    exit 0
} catch {
    Write-Status error $_.Exception.Message
    exit 1
}
