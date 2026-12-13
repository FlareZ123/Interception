# Restore a missing USB mouse

Use this when Device Manager shows a started USB mouse, its exact collection is
missing from Windows Raw Input, and Oblita Interception is attached. It targets
the failure described in [upstream issue 25](https://github.com/oblitum/Interception/issues/25).
This symptom can also have other causes. An idle mouse should still be listed.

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

## Attempt recovery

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
   A veto, timeout or request for a reboot stops the attempt. A timed-out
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
