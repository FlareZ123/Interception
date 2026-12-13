# Windows 11 reconnect driver (development)

**Unsigned. Do not install on a working PC.** This fork has no production signature
or class-filter installer. Do not copy these files into Windows, register them in
UpperFilters, or point an existing installer at them. An unloaded input filter can
leave a machine without a working keyboard or mouse.

## What was changed

The [public Interception tree](https://github.com/oblitum/Interception#license)
contains the client library. Its original kernel driver sources are available
separately under a commercial license. This directory uses the MIT-licensed
[OpenInputBridge source at 413e7d0](https://github.com/Applet-LLC/OpenInputBridge/tree/413e7d0a8b187519fa58642f67d83ed326e993ac/driver)
as an independent implementation. See [LICENSE](LICENSE) for the upstream notice.
References to upstream docs in code comments refer to [that project's docs](https://github.com/Applet-LLC/OpenInputBridge/tree/413e7d0a8b187519fa58642f67d83ed326e993ac/docs).
The optional submodule is a reference copy. The files here are sufficient to build
from the repository archive with no submodule checkout.

Both filters use a fixed pool of reusable device IDs. The default split remains
ten keyboards and ten mice. A device arriving after all slots fill can still pass
physical input through, but needs to be enumerated again to obtain an available ID.
Applications should re-identify devices after reconnects.

* [Mouse](mouse/mousefilter.c) and [keyboard](keyboard/kbdfilter.c) register
  [KMDF removal cleanup](https://learn.microsoft.com/en-us/windows-hardware/drivers/ddi/wdfdevice/nc-wdfdevice-evt_wdf_device_self_managed_io_cleanup).
  Object cleanup remains a fallback for incomplete adds. Sleep does not free slots.
* [Slot release](common/slots.c) searches for the departing device's handle under
  the assignment lock. A failed queue creation can leave a zero-initialized
  device context. Previously its cleanup could evict the unrelated device at
  index zero. A second cleanup after slot reuse is now harmless as well.
* The original Interception client API and device names are unchanged. In this
  development build only SYSTEM and administrators have access to privileged
  control devices. Unelevated automation clients cannot open them. Hardware,
  client behaviour, locking, sleep and actual removal timing need lab testing.

The partial-add bug was reproduced in a simulation of the pinned open-source
driver. It is not evidence that the proprietary driver uses the same code.
This change targets loss of input after repeated enumeration. It cannot stop USB
resets, restore a lost radio link, or establish what caused a particular outage.

## Build and verify

Use Windows x64, Visual Studio 2022 C++ Build Tools, Windows SDK and WDK
10.0.26100.0 (including KMDF 1.33), and Python 3.9+ on PATH.
From the repository root in an ordinary command prompt, run

```bat
driver\build.cmd
```

The script runs the [lifetime tests](../tools/reconnect-test/README.md),
compiles both x64 drivers with MSVC, checks the INF files with InfVerif,
checks imports with ApiValidator and creates unsigned catalogs with Inf2Cat.
The target is Windows 11 x64 22H2 or later. Output is in
`driver\out\unsigned`. For another build supply a fresh directory, for example
`driver\build.cmd driver\out\second`. The build never installs a certificate or
driver, modifies device state, or reboots the machine.

## What remains before installation

An independent publisher must arrange [Microsoft driver signing](https://learn.microsoft.com/en-us/windows-hardware/drivers/dashboard/code-signing-reqs)
and provide an installer that verifies both complete packages before changing
either class stack. A signed upstream catalog does not cover changed binaries.
The INF files alone do not configure the filters. An installable release needs
tested rollback and clean removal as well.

On an isolated test PC with a recovery image, verify normal boot and uninstall.
Check input across sleep/resume and repeated USB receiver and cable cycles. Test with a
touchpad, more than ten arrivals, an open client and a simulated failed add.
Confirm that Windows continues to receive motion and clicks, that clients can
re-identify returning devices, and that the keyboard remains available throughout.
Run driver verification and hardware compatibility tests there before deployment.

The [separate publisher release](https://github.com/Applet-LLC/OpenInputBridge/releases)
is a signed commercial alternative with an evaluation option. It does not contain
this branch's changes. Follow the publisher's directions during planned downtime.
Never run overlapping copies of the input filters.
