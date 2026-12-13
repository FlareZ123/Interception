# Standalone tests. No imports, driver calls, device restarts or elevated permissions.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Recovery.ps1')
$script:id = 'HID\VID_ABCD&PID_DEAD&MI_00\7&1234&0&0000'
$script:other = 'HID\VID_ABCD&PID_DEAD&MI_01&Col02\7&5678&0&0001'
$script:cable = 'HID\VID_ABCD&PID_BEEF&MI_00\7&1234&0&0000'
$script:total = 0

function Assert-True([bool]$Value, [string]$Message) {
    if (-not $Value) { throw $Message }
}

function Assert-Throws([scriptblock]$Action, [string]$Pattern) {
    try { & $Action } catch {
        if ($_.Exception.Message -match $Pattern) { return }
        throw
    }
    throw "Expected an error matching $Pattern."
}

function Test-Case([string]$Title, [scriptblock]$Action) {
    $script:admin = $true
    $script:original = @('mouse','mouclass')
    $script:filters = $script:original
    $script:history = @()
    $script:failure = ''
    $script:arrival = $script:cable
    $script:attached = @($script:id, 'HID\TOUCHPAD')
    $script:backup = @('HID\TOUCHPAD')
    $script:polls = 0
    $script:state = [pscustomobject]@{
        Id = $script:id
        Stack = @('\Driver\mouclass','\Driver\mouse','\Driver\Vendor','\Driver\mouhid','\Driver\HidUsb')
        Visible = $false
        NeedsRestart = $false
        BackupMouse = $true
        Legacy = $true
        Filters = $script:original
        LocalSession = $true
    }
    & $Action
    $script:total++
    Write-Output "PASS $Title"
}

# Replace the Windows boundary. Tests run without loading WindowsMouse.cs.
function Test-MouseAdmin { $script:admin }
function Get-MouseState { $script:state }
function Get-MouseFilterList { $script:filters }
function Get-PresentMice {
    if ($script:filters.Count -eq 1) {
        $script:polls++
        if ($script:failure -eq 'arrival') { throw 'Arrival check interrupted.' }
        if ($script:polls -ge 2) { return @($script:attached + $script:arrival) }
    }
    return $script:attached
}
function Get-RawMice { $script:backup }
function Get-StartedMouseStack([string]$Id) {
    if ($script:polls -lt 3) { throw 'Starting' }
    return @('\Driver\mouhid','\Driver\HidUsb','\Driver\mouclass')
}
function Get-RestartVeto { if ($script:failure -eq 'veto') { 'RazerAppEngine.exe' } }
function Start-Sleep { param([int]$Milliseconds) }
function Set-MouseFilterList([bool]$Enabled) {
    if ($Enabled) {
        if ($script:failure -eq 'restore') { throw 'Restoration rejected.' }
        $script:history += 'restore'
        $script:filters = $script:original
    } else {
        if ($script:failure -eq 'write') { throw 'Write rejected.' }
        $script:history += 'omit'
        if ($script:failure -ne 'nochange') { $script:filters = @('mouclass') }
    }
}
function Restart-OneMouse([string]$Id) {
    Assert-True ($Id -eq $script:id) 'Attempted to restart a different device.'
    Assert-True (($script:filters -join ',') -ceq 'mouclass') 'Required filter was lost.'
    $script:history += 'restart'
    if ($script:failure -eq 'restart') { throw 'Restart vetoed.' }
    if ($script:failure -eq 'veto') { return 50 }
    if ($script:failure -eq 'race') { $script:filters = @('OtherFilter','mouclass') }
}
function Invoke-TestRecovery { Invoke-MouseRecovery 'ABCD:DEAD' 'MI_00' $script:id }
function Assert-NoChanges { Assert-True ($script:history.Count -eq 0) 'Unexpected write.' }

Test-Case 'Select only the exact requested interface' {
    $pick = Get-RecoveryTarget @($script:other, 'HID\TOUCHPAD', $script:id) 'abcd:dead' 'MI_00'
    Assert-True ($pick -eq $script:id) 'Wrong target.'
}
Test-Case 'Reject ambiguous matches' {
    Assert-Throws { Get-RecoveryTarget @($script:id, ($script:id + '1')) 'ABCD:DEAD' 'MI_00' } 'found 2'
}
Test-Case 'Reject missing device' {
    Assert-Throws { Get-RecoveryTarget @($script:other) 'ABCD:DEAD' 'MI_00' } 'found 0'
}
Test-Case 'Reject malformed identifiers' {
    Assert-Throws { Get-RecoveryTarget @($script:id) 'ABCD:*' 'MI_00' } 'Expected VID'
    Assert-Throws { Get-RecoveryTarget @($script:id) 'ABCD:DEAD' 'MI_00 /reboot' } 'Expected VID'
    Assert-Throws { Get-RecoveryTarget @(($script:id + '"')) 'ABCD:DEAD' 'MI_00' } 'found 0'
}
Test-Case 'Refuse an ordinary user token' {
    $script:admin = $false
    Assert-Throws { Invoke-TestRecovery } 'administrator'
    Assert-NoChanges
}
Test-Case 'Refuse a mouse that recovered spontaneously' {
    $script:state.Visible = $true
    Assert-Throws { Invoke-TestRecovery } 'Already present'
    Assert-NoChanges
}
Test-Case 'Protect the only pointer' {
    $script:state.BackupMouse = $false
    Assert-Throws { Invoke-TestRecovery } 'separate mouse'
    Assert-NoChanges
}
Test-Case 'Refuse remote session' {
    $script:state.LocalSession = $false
    Assert-Throws { Invoke-TestRecovery } 'local Windows'
    Assert-NoChanges
}
Test-Case 'Refuse another driver with the same service name' {
    $script:state.Legacy = $false
    Assert-Throws { Invoke-TestRecovery } 'original Oblita'
    Assert-NoChanges
}
Test-Case 'Do not overwrite extra filters' {
    $script:state.Filters = @('mouse','VendorFilter','mouclass')
    Assert-Throws { Invoke-TestRecovery } 'Unsupported'
    Assert-NoChanges
}
Test-Case 'Reject an unexpected driver stack' {
    $script:state.Stack = @('\Driver\mouclass','\Driver\mouhid')
    Assert-Throws { Invoke-TestRecovery } 'Missing'
    Assert-NoChanges
}
Test-Case 'Reject replacement hardware after confirmation' {
    $script:state.Id = $script:other
    Assert-Throws { Invoke-TestRecovery } 'changed after'
    Assert-NoChanges
}
Test-Case 'Write failure does not restart a device' {
    $script:failure = 'write'
    Assert-Throws { Invoke-TestRecovery } 'Write rejected'
    Assert-NoChanges
}
Test-Case 'Readback failure before restart' {
    $script:failure = 'nochange'
    Assert-Throws { Invoke-TestRecovery } 'failed verification'
    Assert-True (($script:history -join ',') -eq 'omit') 'Unexpected restart.'
}
Test-Case 'Restore after a failed restart' {
    $script:failure = 'restart'
    Assert-Throws { Invoke-TestRecovery } 'Restart vetoed'
    Assert-True (($script:history -join ',') -eq 'omit,restart,restore') 'Restore missing.'
    Assert-True (($script:filters -join ',') -ceq 'mouse,mouclass') 'Wrong filter order.'
}
Test-Case 'Concurrent changes survive cleanup' {
    $script:failure = 'race'
    Assert-Throws { Invoke-TestRecovery } 'concurrently'
    Assert-True (($script:filters -join ',') -ceq 'OtherFilter,mouclass') 'Unexpected overwrite.'
}
Test-Case 'Failed restoration is reported' {
    $script:failure = 'restore'
    Assert-Throws { Invoke-TestRecovery } 'Restoration rejected'
}
Test-Case 'Successful restart alone is not proof of recovery' {
    Invoke-TestRecovery
    Assert-Throws { Wait-MouseResult 'ABCD:DEAD' 'MI_00' $script:id } 'not confirmed'
    Assert-True (($script:history -join ',') -eq 'omit,restart,restore') 'Unexpected extra attempt.'
}
Test-Case 'Require original device to return in Raw Input' {
    Invoke-TestRecovery
    $script:state.Visible = $true
    $result = Wait-MouseResult 'ABCD:DEAD' 'MI_00' $script:id
    Assert-True ($result.Visible -and $result.Id -eq $script:id) 'Expected Raw Input.'
    Assert-True (($script:history -join ',') -eq 'omit,restart,restore') 'Wrong order.'
}
Test-Case 'Recovery after interruption and idempotent restoration' {
    $script:filters = @('mouclass')
    Restore-MouseFilters
    Restore-MouseFilters
    Assert-True (($script:history -join ',') -ceq 'restore') 'Unexpected write count.'
}
Test-Case 'Name the actual vetoing app after registration is restored' {
    $script:failure = 'veto'
    Assert-Throws { Invoke-TestRecovery } '50.*RazerAppEngine.exe'
    Assert-True (($script:history -join ',') -eq 'omit,restart,restore') 'Restore missing.'
}
Test-Case 'Do not assume an app cause for every error 50' {
    Assert-True ((Format-RestartFailure 50 $script:id (Get-Date)) -notmatch 'RazerAppEngine') 'False positive.'
}
Test-Case 'Pending reboot blocks further PnPUtil requests' {
    $script:state.NeedsRestart = $true
    Assert-Throws { Invoke-TestRecovery } 'pending reboot'
    Assert-NoChanges
}
Test-Case 'Cable can arrive independently of a reboot-pending receiver' {
    $script:state.NeedsRestart = $true
    $target = Invoke-MouseRecovery 'ABCD:DEAD' 'MI_00' $script:id -CableUsbId 'ABCD:BEEF'
    Assert-True ($target -ceq $script:cable) 'Wrong wired device.'
    Assert-True ($script:polls -eq 3) 'Restored before the stack started.'
    Assert-True (($script:history -join ',') -eq 'omit,restore') 'Unexpected restart or restore failure.'
}
Test-Case 'Cable must start disconnected' {
    $script:attached += $script:cable
    Assert-Throws { Invoke-MouseRecovery 'ABCD:DEAD' 'MI_00' $script:id -CableUsbId 'ABCD:BEEF' } 'already connected'
    Assert-NoChanges
}
Test-Case 'Wrong vendor or mode rejected before write' {
    Assert-Throws { Invoke-MouseRecovery 'ABCD:DEAD' 'MI_00' $script:id -CableUsbId 'BBBB:BEEF' } 'same vendor'
    Assert-Throws { Invoke-MouseRecovery 'ABCD:DEAD' 'MI_00' $script:id -CableUsbId 'ABCD:BEEF' -PhysicalReconnect } 'one recovery'
    Assert-NoChanges
}
Test-Case 'Backup pointer lost before change' {
    $script:backup = @()
    Assert-Throws { Invoke-MouseRecovery 'ABCD:DEAD' 'MI_00' $script:id -CableUsbId 'ABCD:BEEF' } 'no longer available'
    Assert-NoChanges
}
Test-Case 'Restore on failure during physical arrival' {
    $script:failure = 'arrival'
    Assert-Throws { Invoke-MouseRecovery 'ABCD:DEAD' 'MI_00' $script:id -CableUsbId 'ABCD:BEEF' } 'interrupted'
    Assert-True (($script:history -join ',') -eq 'omit,restore') 'Restore missing.'
}
Test-Case 'Physical reconnect requires the same device' {
    $script:attached = @('HID\TOUCHPAD')
    $script:arrival = $script:id + '9'
    Assert-Throws { Invoke-MouseRecovery 'ABCD:DEAD' 'MI_00' $script:id -PhysicalReconnect } 'different instance'
    Assert-True (($script:history -join ',') -eq 'omit,restore') 'Restore missing.'
}
Test-Case 'Physical reconnect skips PnPUtil' {
    $script:state.NeedsRestart = $true
    $script:attached = @('HID\TOUCHPAD')
    $script:arrival = $script:id
    $target = Invoke-MouseRecovery 'ABCD:DEAD' 'MI_00' $script:id -PhysicalReconnect
    Assert-True ($target -ceq $script:id) 'Wrong returning device.'
    Assert-True (($script:history -join ',') -eq 'omit,restore') 'Unexpected restart or restore failure.'
}
Test-Case 'Arrival timer expires without a device' {
    Assert-Throws { Wait-PhysicalArrival 'ABCD:BEEF' 'MI_00' '' -Seconds 0 } 'Timed out'
}
Write-Output "$script:total tests passed."
