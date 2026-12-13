[CmdletBinding(DefaultParameterSetName='Inspect')]
param(
    [Parameter(Mandatory, ParameterSetName='Inspect')]
    [Parameter(Mandatory, ParameterSetName='Recover')]
    [string]$UsbId,
    [Parameter(ParameterSetName='Inspect')]
    [Parameter(ParameterSetName='Recover')]
    [string]$Collection = 'MI_00',
    [Parameter(Mandatory, ParameterSetName='Recover')][switch]$Recover,
    [Parameter(Mandatory, ParameterSetName='Restore')][switch]$RestoreRegistration
)

$ErrorActionPreference = 'Stop'
if (-not [Environment]::Is64BitProcess -or [Environment]::OSVersion.Platform -ne 'Win32NT') {
    throw 'Use 64-bit PowerShell on Windows.'
}
if (-not ('MouseRecovery.WindowsMouse' -as [type])) {
    Add-Type -Path (Join-Path $PSScriptRoot 'WindowsMouse.cs')
}
. (Join-Path $PSScriptRoot 'Recovery.ps1')

if ($RestoreRegistration) {
    if (-not (Test-MouseAdmin) -or -not [MouseRecovery.WindowsMouse]::LegacyDriver()) {
        throw 'Restoration requires the original Interception driver and an administrator console.'
    }
    Write-Host 'Only use this if a previous recovery was interrupted during the temporary change.'
    if ((Read-Host 'Type RESTORE to restore the previous mouse class registration') -cne 'RESTORE') { return }
    $restoreGuard = New-Object System.Threading.Mutex($false, 'Global\InterceptionMouseRecovery')
    $ownsRestore = $false
    try {
        try { $ownsRestore = $restoreGuard.WaitOne(0) } catch [Threading.AbandonedMutexException] { $ownsRestore = $true }
        if (-not $ownsRestore) { throw 'Another recovery is in progress.' }
        Restore-MouseFilters
    } finally {
        if ($ownsRestore) { $restoreGuard.ReleaseMutex() }
        $restoreGuard.Dispose()
    }
    Write-Host 'Original Interception mouse class registration verified.'
    return
}

$state = Get-MouseState $UsbId $Collection
Write-Host "Selected mouse      $($state.Id)"
Write-Host "Raw Input visible   $($state.Visible)"
Write-Host "Other pointer       $($state.BackupMouse)"
Write-Host "Interception driver $($state.Legacy)"
Write-Host "Current stack       $($state.Stack -join ' > ')"
Write-Host "Mouse filters       $($state.Filters -join ', ')"
if ($state.Visible) {
    Write-Host 'Windows lists this mouse in Raw Input. Test movement and clicks. No changes made.'
    return
}
Assert-EligibleMouse $state
Write-Host 'This started USB mouse is missing from Raw Input and is eligible for a recovery attempt.'
if (-not $Recover) {
    Write-Host 'Read-only inspection complete. No changes made.'
    return
}
if (-not (Test-MouseAdmin)) { throw 'Right-click the recovery launcher and choose Run as administrator.' }
Write-Host ''
Write-Host 'Keep this window open and leave all USB devices connected during recovery.'
Write-Host 'This temporarily changes the system mouse filter list and requests a restart'
Write-Host 'of the selected mouse interface only. A mouse connecting during this time'
Write-Host 'could also skip Interception. No keyboard changes or Windows reboot.'
Write-Host 'Use a working touchpad or other pointer. Continue only if this is safe.'
if ((Read-Host 'Type RECOVER to proceed, or press Enter to cancel') -cne 'RECOVER') {
    Write-Host 'Cancelled. No changes made.'
    return
}

$guard = New-Object System.Threading.Mutex($false, 'Global\InterceptionMouseRecovery')
$held = $false
try {
    try { $held = $guard.WaitOne(0) } catch [Threading.AbandonedMutexException] { $held = $true }
    if (-not $held) { throw 'Another recovery is in progress.' }
    Invoke-MouseRecovery $UsbId $Collection $state.Id
    $after = Wait-MouseResult $UsbId $Collection $state.Id
    Write-Host "Updated stack       $($after.Stack -join ' > ')"
    Write-Host 'Windows now lists the selected interface in Raw Input. Test movement and clicks.'
    if ($after.Stack -notcontains '\Driver\mouse') {
        Write-Host 'This mouse is outside Interception until it reconnects or Windows restarts.'
    }
} finally {
    if ($held) { $guard.ReleaseMutex() }
    $guard.Dispose()
}
