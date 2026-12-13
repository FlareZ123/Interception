# Restore a missing USB mouse

Use this when Device Manager shows a started USB mouse, its exact collection is
missing from Windows Raw Input, and Oblita Interception is attached. It targets
the failure described in [upstream issue 25](https://github.com/oblitum/Interception/issues/25).
This symptom can also have other causes. An idle mouse should still be listed.

## Windows x64 download

Extract the complete ZIP to an empty folder. Open **MouseRecovery.exe** for a
read-only check of the original Basilisk V3 Pro receiver. If both movement and
clicks work, leave the device alone. For recovery, use **Run as administrator**,
choose **R**, type **RECOVER** and follow both prompts. The temporary change
affects the mouse class. Keep an independent working pointer available and
avoid connecting other devices.

The receiver sequence restored wireless movement and clicks on one Windows 11
PC without rebooting. The wired option **C** has simulated coverage only.
This unsigned package includes the original PowerShell recovery path, a compiled
launcher and its dependency checks. The launcher checks file consistency, which
cannot establish publisher identity. Review the source and verify the checksum.
Local execution policy can prevent unsigned scripts from running.

Use `MouseRecovery.exe --check` for noninteractive inspection. Exit codes are
0 for a visible receiver, 1 for an error, 2 for invalid arguments, 4 for
unsupported or incomplete prerequisites, and 5 for a possible recovery.
The launcher has no unattended recovery switch.

## Check first

Use 64-bit Windows PowerShell or PowerShell 7 at the local Windows console. The
example targets the primary mouse collection on a Basilisk V3 Pro receiver.
Run these commands from this folder. The first two commands only inspect state.

~~~powershell
pnputil.exe /enum-devices /class Mouse /connected /stack
.\MouseRecovery.ps1 -UsbId '1532:00AB' -Collection 'MI_00'
~~~

For another USB mouse, match VID, PID and the complete collection in the HID
instance ID. The tool rejects missing or ambiguous matches. It requires a working
second pointer listed by Windows, a started USB mouse stack, the original
Interception driver and exactly the mouse class filters `mouse` followed by
`mouclass`. Confirm the second pointer actually works. Stop if current work
depends on this mouse or its automation.

## Pick a recovery mode

The inspection prints the device's Windows reboot flag. When it is set,
the tool refuses further PnPUtil requests for this device. A process veto
can set this flag even if the device's problem code is zero. Closing the
process afterward may leave the flag set.

The following options require administrator rights and a working backup
pointer. Each asks for `RECOVER` before making changes. All temporarily
remove Interception from the **system-wide mouse class list**. Do not
reconnect other hardware while the change is active. The tool restores
the list on success, error or timeout, then checks the target in Raw Input.
Keep the window open through the restoration message.

### Connect a separate wired interface (experimental)

Use this as an alternative to the physical receiver reconnect for a mouse
with a known, separate wired USB product ID. In this example the receiver
is `1532:00AB` and the wired mouse is `1532:00AA`. Only use these IDs for the
matching Basilisk V3 Pro model.

~~~powershell
.\MouseRecovery.ps1 -UsbId '1532:00AB' -Recover -CableUsbId '1532:00AA'
~~~

Leave the receiver plugged in and start with the cable disconnected from
the mouse. When prompted, connect a USB data cable within 30 seconds. The
tool waits for the wired stack to start, restores the filter list and checks
the **wired** instance. Leave the cable connected if movement and clicks work.
This option makes no software restart request and leaves the receiver alone.

### Reconnect the receiver physically (recommended)

~~~powershell
.\MouseRecovery.ps1 -UsbId '1532:00AB' -Recover -PhysicalReconnect
~~~

Use this only if every device paired with the receiver can disconnect briefly.
Start with the receiver connected and the cable disconnected from the mouse.
Unplug the receiver only at the first prompt. The tool waits up to 45 seconds
for removal before changing anything. When the second prompt appears, plug
the receiver into the same USB port within 30 seconds. The tool checks the
returning instance ID. Windows may retain the reboot flag, and devices sharing
the receiver may also lose their Interception binding until reconnected.

### Request a software restart

In an **administrator** PowerShell window, use the same arguments with
`-Recover` and type `RECOVER` when prompted.

~~~powershell
.\MouseRecovery.ps1 -UsbId '1532:00AB' -Collection 'MI_00' -Recover
~~~

1. The tool checks the device again and serializes attempts. It temporarily
   changes the **system-wide mouse class** filter list to just the Microsoft
   mouse class driver through SetupAPI. Existing running devices keep their stacks.
   Any other mouse connecting during this short window could miss Interception.
2. It asks PnPUtil to restart only the selected HID mouse instance. Associated
   child devices such as vendor controls may briefly reconnect. It does not
   restart the receiver, keyboard, touchpad, USB hub, Windows or any application.
3. It restores the original class list in a finally block and checks the result.
   A veto, timeout or request for a reboot stops the attempt. On failure it
   checks Kernel-PnP event 225 for a blocking application for the same device
   during this attempt. Exit code 50 by itself does not identify a blocker. A timed-out
   PnPUtil request may finish later. An unexpected filter list stops restoration
   to avoid overwriting concurrent changes.
4. It checks for the same mouse in Raw Input for up to eight seconds. Test
   movement and clicks yourself. If recovered, mouse automation through this
   interface may be unavailable until it next reconnects. The original issue
   may recur at that point. There is no slot counter reset.

Keep the window open. Avoid connecting devices or installing drivers during
recovery. If Windows refuses to rebuild the stack, leave the working pointer
connected and schedule a normal restart when convenient.

## If interrupted

A power loss or terminated process can interrupt restoration. Use the inspection
command above to read the class filters. If this tool was interrupted and only
`mouclass` remains, the following administrator command restores the original
registration after confirmation. It does not restart any device.

~~~powershell
.\MouseRecovery.ps1 -RestoreRegistration
~~~

Do not use this to reverse a separate driver uninstall. Leave unexpected lists
alone. The tool never edits the keyboard class, installs a service or modifies
a driver binary.

## Verification

Run `./Test-Recovery.ps1` without administrator privileges. It uses a fake
backend for all writes and restarts. Test a real recovery only with a working
backup pointer. Check Raw Input and movement afterward, then compare the
class filters to the original pair. Windows can require a full restart.

Microsoft documents [class filter changes and device restarts](https://learn.microsoft.com/en-us/windows-hardware/drivers/devtest/devcon-classfilter),
[SetupAPI class properties](https://learn.microsoft.com/en-us/windows/win32/api/setupapi/nf-setupapi-setupdisetclassregistrypropertyw)
and [PnPUtil restart semantics](https://learn.microsoft.com/en-us/windows-hardware/drivers/devtest/pnputil-command-syntax#restart-device).

## Build the portable ZIP

Use Windows x64 with .NET Framework 4.8, Windows PowerShell 5.1 and Python 3.9+
from the repository root. No driver installation or administrator token is needed.

~~~powershell
python -I -B tools/mouse-recovery/packaging/build.py --out build/mouse-recovery
~~~

The builder runs the recovery tests, compiles the x64 launcher, packages only
the launcher, scripts, C# helper and guides, then extracts the archive into a
temporary folder. A separate process simulates the receiver reconnect from
the packaged entry point. The executable is checked without making changes,
including rejection of altered and missing scripts. A SHA-256 file accompanies
the ZIP. The optional replacement driver is not needed to build or run it.
