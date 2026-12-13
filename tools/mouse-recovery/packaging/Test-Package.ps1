# Exercise the extracted entry point against a synthetic receiver and touchpad.
# The separate test process never loads WindowsMouse.cs or calls a device API.
param([Parameter(Mandatory)][string]$Folder)
$ErrorActionPreference = 'Stop'
if ('MouseRecovery.WindowsMouse' -as [type]) { throw 'A fresh PowerShell process is required.' }
Add-Type -TypeDefinition @'
namespace MouseRecovery {
    public static class WindowsMouse {
        const string Target = @"HID\VID_1532&PID_00AB&MI_00\7&1234&0&0000";
        const string Pad = @"HID\TEST";
        public static string Log = "";
        public static bool ClassEnabled = true, Attached = true, Visible = false;
        public static int Snapshots = 0, Prompts = 0;
        public static bool IsAdmin() { return true; }
        public static bool LegacyDriver() { return true; }
        public static bool NeedsRestart(string id) { return Attached; }
        public static string[] Present() {
            Snapshots++;
            if (Snapshots >= 3 && Snapshots <= 5) return new [] {Pad};
            if (Snapshots == 6) {
                if (ClassEnabled) throw new System.Exception("Reconnected with the original filter active.");
                Attached = false;
                Visible = true;
                Log += "arrival ";
            }
            return new [] {Target,Pad};
        }
        public static string[] RawMice() {
            return Visible ? new [] {Pad,Target} : new [] {Pad};
        }
        public static string[] Filters() {
            return ClassEnabled ? new [] {"mouse","mouclass"} : new [] {"mouclass"};
        }
        public static void SetLegacyMouse(bool enabled) {
            if (enabled == ClassEnabled) throw new System.Exception("Unexpected repeated toggle.");
            Log += enabled ? "restore " : "omit ";
            ClassEnabled = enabled;
        }
        public static string[] StartedStack(string id) {
            if (id != Target) throw new System.Exception("Wrong device selected.");
            return new [] { @"\Driver\mouclass", @"\Driver\mouhid", @"\Driver\HidUsb",
                            Attached ? @"\Driver\mouse" : @"\Driver\vendor" };
        }
    }
}
'@
function Read-Host {
    [MouseRecovery.WindowsMouse]::Prompts++
    if ([MouseRecovery.WindowsMouse]::Prompts -gt 1) { throw 'Recovery prompted on a healthy device.' }
    return 'RECOVER'
}
$entry = Join-Path $Folder 'MouseRecovery.ps1'
if (-not [MouseRecovery.WindowsMouse]::Attached) { throw 'Mock backend setup failed.' }
& $entry -UsbId '1532:00AB' -Recover -PhysicalReconnect 6>$null
if ([MouseRecovery.WindowsMouse]::Log -cne 'omit arrival restore ' -or
    -not [MouseRecovery.WindowsMouse]::ClassEnabled -or [MouseRecovery.WindowsMouse]::Attached -or
    -not [MouseRecovery.WindowsMouse]::Visible -or [MouseRecovery.WindowsMouse]::Prompts -ne 1) {
    throw 'Physical reconnect did not produce the expected sequence.'
}
& $entry -UsbId '1532:00AB' -Recover -PhysicalReconnect 6>$null
if ([MouseRecovery.WindowsMouse]::Log -cne 'omit arrival restore ' -or [MouseRecovery.WindowsMouse]::Prompts -ne 1) {
    throw 'A second invocation attempted to change a healthy mouse.'
}
Write-Output 'PASS: packaged script, reboot-pending receiver, physical reconnect and healthy rerun'
