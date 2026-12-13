# Functions are separate so tests can substitute an in-memory Windows backend.
Set-StrictMode -Version Latest

function Get-RecoveryTarget {
    param([string[]]$Present, [string]$UsbId, [string]$Collection, [switch]$AllowAbsent)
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
    if ($AllowAbsent -and $targets.Count -eq 0) { return }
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
        NeedsRestart = [MouseRecovery.WindowsMouse]::NeedsRestart($id)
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
function Get-PresentMice { [MouseRecovery.WindowsMouse]::Present() }
function Get-RawMice { [MouseRecovery.WindowsMouse]::RawMice() }
function Get-StartedMouseStack([string]$Id) { [MouseRecovery.WindowsMouse]::StartedStack($Id) }

function Wait-ReceiverRemoval {
    param([string]$UsbId, [string]$Collection, [string]$ExpectedId)
    Write-Host 'UNPLUG only the selected USB receiver now. Wait for the next prompt before reconnecting it.'
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $missing = 0
    while ($clock.Elapsed.TotalSeconds -lt 45) {
        $id = Get-RecoveryTarget @(Get-PresentMice) $UsbId $Collection -AllowAbsent
        if ($id -and $id -ne $ExpectedId) { throw 'Device changed while waiting for removal.' }
        if ($id) { $missing = 0 } else { $missing++ }
        if ($missing -ge 2) { return }
        Start-Sleep -Milliseconds 200
    }
    throw 'Receiver was not removed in time. No changes were made.'
}

function Assert-ReadyForArrival {
    param([string]$UsbId, [string]$Collection, [string]$SourceId)
    $present = @(Get-PresentMice)
    if (Get-RecoveryTarget $present $UsbId $Collection -AllowAbsent) {
        throw 'The target is already connected. Unplug it and start again.'
    }
    $other = @(Get-RawMice | Where-Object { $present -contains $_ -and
        ($_ -split '&MI_')[0] -ne ($SourceId -split '&MI_')[0] })
    if ($other.Count -eq 0) { throw 'Backup pointer no longer available. No changes made.' }
}

function Wait-PhysicalArrival {
    param([string]$UsbId, [string]$Collection, [string]$ExpectedId, [int]$Seconds = 30)
    $clock = [Diagnostics.Stopwatch]::StartNew()
    if ($ExpectedId) {
        Write-Host 'PLUG THE RECEIVER BACK into the same USB port now. You have 30 seconds.' -ForegroundColor Cyan
    } else {
        Write-Host 'CONNECT THE MOUSE BY USB CABLE NOW. Leave the receiver in place. You have 30 seconds.' -ForegroundColor Cyan
    }
    while ($clock.Elapsed.TotalSeconds -lt $Seconds) {
        $id = Get-RecoveryTarget @(Get-PresentMice) $UsbId $Collection -AllowAbsent
        if ($id) {
            if ($ExpectedId -and $id -ne $ExpectedId) { throw 'The returning device has a different instance ID.' }
            # The devnode can appear before its driver stack is started.
            $stack = @()
            try { $stack = @(Get-StartedMouseStack $id) } catch { $stack = @() }
            if ($stack -contains '\Driver\mouhid' -and $stack -contains '\Driver\HidUsb') { return $id }
        }
        Start-Sleep -Milliseconds 200
    }
    throw 'Timed out waiting for the selected USB mouse interface to start.'
}

function Get-RestartVeto {
    param([string]$Id, [datetime]$Since)
    # Event 225 identifies the process holding this device or one of its children.
    # Never infer the process from an exit code, or expose a command line.
    try {
        $query = @{ LogName='System'; ProviderName='Microsoft-Windows-Kernel-PnP'; Id=225; StartTime=$Since }
        foreach ($event in (Get-WinEvent -FilterHashtable $query -MaxEvents 24 -ErrorAction Stop)) {
            $fields = @{}
            foreach ($value in ([xml]$event.ToXml()).Event.EventData.Data) {
                $fields[$value.Name] = $value.InnerText
            }
            if ($fields['DeviceInstance'] -eq $Id -and $fields['ProcessName']) {
                return [IO.Path]::GetFileName($fields['ProcessName'])
            }
        }
    } catch { return }
}

function Format-RestartFailure {
    param([int]$Code, [string]$Id, [datetime]$Since)
    $reason = [ComponentModel.Win32Exception]::new($Code).Message
    $app = Get-RestartVeto $Id $Since
    $message = "PnPUtil returned $Code ($reason)"
    if ($app) {
        $message += " Windows reports that $app blocked this device restart."
        if ($app -eq 'RazerAppEngine.exe') { $message += ' Exit Synapse from the tray before retrying.' }
    }
    if ($app -or $Code -eq 50) { $message += ' You can also use -PhysicalReconnect with -Recover.' }
    return "$message No Windows restart was requested by this tool."
}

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
            # Resolve the error after restoring the class list.
            return $process.ExitCode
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
    param([string]$UsbId, [string]$Collection, [string]$ExpectedId,
          [switch]$PhysicalReconnect, [string]$CableUsbId)
    if (-not (Test-MouseAdmin)) { throw 'Recovery requires an administrator console.' }
    # Recheck after the prompt and before any class change.
    $state = Get-MouseState $UsbId $Collection
    Assert-EligibleMouse $state
    if ($state.Id -ne $ExpectedId) { throw 'Mouse changed after selection.' }
    $returnId = $ExpectedId
    $targetUsbId = $UsbId
    if ($CableUsbId) {
        if ($PhysicalReconnect -or $CableUsbId -eq $UsbId -or
            $CableUsbId -notmatch '\A[0-9A-F]{4}:[0-9A-F]{4}\z' -or
            $CableUsbId.Substring(0,4) -ne $UsbId.Substring(0,4)) {
            throw 'Choose one recovery mode and a distinct wired product ID from the same vendor.'
        }
        $targetUsbId = $CableUsbId
        $returnId = ''
    } elseif ($PhysicalReconnect) {
        Wait-ReceiverRemoval $UsbId $Collection $ExpectedId
    } elseif ($state.NeedsRestart) {
        throw 'Windows marked this interface pending reboot. Use the USB cable or physical reconnect option.'
    }
    if ($PhysicalReconnect -or $CableUsbId) {
        Assert-ReadyForArrival $targetUsbId $Collection $ExpectedId
    }
    $changed = $false
    $started = Get-Date
    $result = $null
    try {
        Set-MouseFilterList $false
        $changed = $true
        $minimal = @(Get-MouseFilterList)
        if ($minimal.Count -ne 1 -or $minimal[0] -cne 'mouclass') { throw 'Temporary filter change failed verification.' }
        if ($PhysicalReconnect -or $CableUsbId) {
            $returnId = Wait-PhysicalArrival $targetUsbId $Collection $returnId
        } else {
            $result = Restart-OneMouse $state.Id
        }
    } finally {
        if ($changed) {
            try { Restore-MouseFilters }
            catch {
                throw "Could not verify restoration. Check the filter list before another attempt. See -RestoreRegistration. $($_.Exception.Message)"
            }
            Write-Host 'Original mouse class filters verified.'
        }
    }
    if ($null -ne $result -and $result -ne 0) {
        throw (Format-RestartFailure $result $state.Id $started)
    }
    return $returnId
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
