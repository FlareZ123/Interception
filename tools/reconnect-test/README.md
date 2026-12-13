# Device lifetime regression tests

The test compiles the fork's actual device-add, slot assignment, release and
cleanup functions from [driver](../../driver) with a small single-threaded KMDF
shim and [the client header](../../library/interception.h). It needs Python 3.9+
and a C11 compiler. No WDK, installation or administrator token is needed.

From the repository root in a Visual Studio x64 developer prompt, run

```bat
python tools\reconnect-test\test_slots.py --cc cl
```

Alternatively use `--cc clang`, `--cc gcc` or `--cc zig cc`.
The [driver build](../../driver/README.md) runs this test before compilation.

The harness exercises each filter separately. It checks all of the following.

* Failure after device creation but before slot assignment preserves slot zero.
* One device keeps slot zero through 10,000 dual-interface arrivals, an extra
  wired device per cycle, and alternating removal order.
* A replacement can take the departing interface's slot before final object
  cleanup. The late cleanup must leave the new owner attached.
* A full or disabled table leaves new devices unassigned without evicting
  existing owners. A freed slot can be reused on the next arrival.

This tests bookkeeping and callback registration. It simulates callback ordering
and locks. It cannot establish kernel concurrency, USB behaviour, input delivery,
hardware compatibility or signing status.
