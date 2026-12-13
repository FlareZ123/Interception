# Standalone tests. No imports, driver calls, device restarts or elevated permissions.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Recovery.ps1')
$script:id = 'HID\VID_ABCD&PID_DEAD&MI_00\7&1234&0&0000'
$script:other = 'HID\VID_ABCD&PID_DEAD&MI_01&Col02\7&5678&0&0001'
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
    $script:state = [pscustomobject]@{
        Id = $script:id
        Stack = @('\Driver\mouclass','\Driver\mouse','\Driver\Vendor','\Driver\mouhid','\Driver\HidUsb')
        Visible = $false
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
Write-Output "$script:total tests passed."
