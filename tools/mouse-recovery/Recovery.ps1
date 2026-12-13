# Functions are separate so tests can substitute an in-memory Windows backend.
Set-StrictMode -Version Latest

function Get-RecoveryTarget {
    param([string[]]$Present, [string]$UsbId, [string]$Collection)
    if ($UsbId -notmatch '\A[0-9A-F]{4}:[0-9A-F]{4}\z' -or
        $Collection -notmatch '\AMI_[0-9A-F]{2}(&Col[0-9A-F]{2})?\z') {
        throw 'Expected VID:PID and MI_XX or MI_XX&ColXX.'
    }
    $parts = $UsbId -split ':'
    $prefix = 'HID\VID_{0}&PID_{1}&{2}\' -f $parts[0], $parts[1], $Collection
    $targets = @($Present | Where-Object {
        $_.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) -and
        $_.Substring($prefix.Length) -match '\A[0-9A-F&]+\z'
    })
    if ($targets.Count -ne 1) { throw "Expected one matching USB mouse interface, found $($targets.Count)." }
    return $targets[0]
}

function Get-MouseState {
    param([string]$UsbId, [string]$Collection)
    $present = [MouseRecovery.WindowsMouse]::Present()
    $id = Get-RecoveryTarget $present $UsbId $Collection
    $stack = [MouseRecovery.WindowsMouse]::StartedStack($id)
    $raw = [MouseRecovery.WindowsMouse]::RawMice()
    [pscustomobject]@{
        Id = $id
        Stack = $stack
        Visible = $raw -contains $id
        BackupMouse = @($raw | Where-Object { $present -contains $_ -and $_ -ne $id -and
            ($_ -split '&MI_')[0] -ne ($id -split '&MI_')[0] }).Count -gt 0
        Legacy = [MouseRecovery.WindowsMouse]::LegacyDriver()
        Filters = [MouseRecovery.WindowsMouse]::Filters()
        LocalSession = [Environment]::UserInteractive -and [Diagnostics.Process]::GetCurrentProcess().SessionId -gt 0 -and
            $env:SESSIONNAME -notlike 'RDP-*'
    }
}

function Assert-EligibleMouse {
    param($State)
    if ($State.Visible) { throw 'Already present in Raw Input. Recovery is unnecessary.' }
    if (-not $State.LocalSession) { throw 'Run this at the local Windows console.' }
    if (-not $State.BackupMouse) { throw 'No separate mouse or touchpad in Raw Input. Stopping.' }
    if (-not $State.Legacy) { throw 'The original Oblita Interception driver was not identified.' }
    if ($State.Filters.Count -ne 2 -or $State.Filters[0] -cne 'mouse' -or $State.Filters[1] -cne 'mouclass') {
        throw 'Unsupported mouse class filters. No changes made.'
    }
    foreach ($required in @('\Driver\mouse','\Driver\mouclass','\Driver\mouhid','\Driver\HidUsb')) {
        if ($State.Stack -notcontains $required) { throw "Missing $required in the live USB mouse stack." }
    }
}

function Get-MouseFilterList { [MouseRecovery.WindowsMouse]::Filters() }
function Set-MouseFilterList([bool]$Enabled) { [MouseRecovery.WindowsMouse]::SetLegacyMouse($Enabled) }
function Test-MouseAdmin { [MouseRecovery.WindowsMouse]::IsAdmin() }

function Restart-OneMouse([string]$Id) {
    # Use the absolute OS binary directly. No shell, wildcard, device group or /reboot.
    if ($Id -notmatch '\AHID\\VID_[0-9A-F]{4}&PID_[0-9A-F]{4}&MI_[0-9A-F]{2}(&Col[0-9A-F]{2})?\\[A-F0-9&]+\z') {
        throw 'Unexpected USB HID instance ID.'
    }
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = [IO.Path]::Combine([Environment]::SystemDirectory, 'pnputil.exe')
    $info.WorkingDirectory = [Environment]::SystemDirectory
    $info.UseShellExecute = $false
    $info.Arguments = '/restart-device "' + $Id + '"'
    $process = [Diagnostics.Process]::Start($info)
    try {
        if (-not $process.WaitForExit(15000)) {
            throw 'PnPUtil is taking too long. Its request may still complete. Do not retry while it is running.'
        }
        if ($process.ExitCode -ne 0) {
            throw "PnPUtil returned $($process.ExitCode). No Windows restart will be requested by this tool."
        }
    } finally { $process.Dispose() }
}

function Restore-MouseFilters {
    $filters = @(Get-MouseFilterList)
    if ($filters.Count -eq 1 -and $filters[0] -ceq 'mouclass') {
        Set-MouseFilterList $true
        $filters = @(Get-MouseFilterList)
    }
    if ($filters.Count -ne 2 -or $filters[0] -cne 'mouse' -or $filters[1] -cne 'mouclass') {
        throw 'Mouse filters changed concurrently or could not be restored. Stopping without overwriting other filters.'
    }
}

function Invoke-MouseRecovery {
    param([string]$UsbId, [string]$Collection, [string]$ExpectedId)
    if (-not (Test-MouseAdmin)) { throw 'Recovery requires an administrator console.' }
    # Recheck after the prompt and before any class change.
    $state = Get-MouseState $UsbId $Collection
    Assert-EligibleMouse $state
    if ($state.Id -ne $ExpectedId) { throw 'Mouse changed after selection.' }
    $changed = $false
    try {
        Set-MouseFilterList $false
        $changed = $true
        $minimal = @(Get-MouseFilterList)
        if ($minimal.Count -ne 1 -or $minimal[0] -cne 'mouclass') { throw 'Temporary filter change failed verification.' }
        Restart-OneMouse $state.Id
    } finally {
        if ($changed) {
            try { Restore-MouseFilters }
            catch {
                throw "Could not verify restoration. Check the filter list before another attempt. See -RestoreRegistration. $($_.Exception.Message)"
            }
            Write-Host 'Original mouse class filters verified.'
        }
    }
}

function Wait-MouseResult {
    param([string]$UsbId, [string]$Collection, [string]$ExpectedId)
    $last = 'The selected mouse did not appear in Raw Input.'
    for ($i = 0; $i -lt 20; $i++) {
        Start-Sleep -Milliseconds 400
        try { $state = Get-MouseState $UsbId $Collection }
        catch { $last = $_.Exception.Message; continue }
        if ($state.Id -ne $ExpectedId) { throw 'Mouse instance changed. Cannot verify the result.' }
        if ($state.Visible) { return $state }
        $last = 'The selected mouse is still missing from Raw Input.'
    }
    throw "$last Recovery was not confirmed. No additional device will be restarted."
}
