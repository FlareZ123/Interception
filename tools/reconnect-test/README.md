# Verify reconnect behaviour in a compatible driver

The optional source under `optional/OpenInputBridge` pins
[OpenInputBridge at 413e7d0](https://github.com/Applet-LLC/OpenInputBridge/tree/413e7d0a8b187519fa58642f67d83ed326e993ac).
This is a third-party implementation with its own licensing and release process.
Its client submodule points to the same upstream revision as the library in this
fork, `39eecbb`. The library's ten mouse IDs remain unchanged.

## Why this approach

The original public repository omits the kernel driver that manages device
connections. A client DLL change cannot repair a filter that has stopped passing
physical mouse input to Windows. In the replacement source, the
[mouse cleanup callback](https://github.com/Applet-LLC/OpenInputBridge/blob/413e7d0a8b187519fa58642f67d83ed326e993ac/driver/mouse/mousefilter.c)
releases a slot, and [the allocator](https://github.com/Applet-LLC/OpenInputBridge/blob/413e7d0a8b187519fa58642f67d83ed326e993ac/driver/common/slots.c)
chooses the first available slot on arrival. It can reuse IDs after a disconnect.
An ID may refer to a different device following reconnection. Applications should
identify devices again before using a cached ID.

## Run the regression test

From the repository root with Python 3.9+ and a C11 compiler available, run

~~~sh
git submodule update --init optional/OpenInputBridge
python tools/reconnect-test/test_slots.py --cc clang
~~~

GCC and `--cc zig cc` are also supported. The test verifies the hash of the
reviewed upstream file, extracts its assign and release functions verbatim
into a temporary directory, and compiles them against a small user-mode shim
and this repository's actual client header. It checks the following behaviour.

* One touchpad remains connected through 10,000 two-interface receiver cycles.
* A wired mouse can arrive and leave on every cycle.
* Filling all ten slots rejects the next assignment without overwriting an
  existing one. Releasing a specific slot makes it immediately usable again.

The test is single-threaded. It does not exercise kernel locking, USB power,
device cleanup timing, input delivery, driver signing or a real device.
No administrator token, installed driver or live mouse is needed.

## Deployment is separate

Cloning, testing or building the client library does not install a driver.
For a planned migration, review the
[publisher's English documentation](https://github.com/Applet-LLC/OpenInputBridge/blob/413e7d0a8b187519fa58642f67d83ed326e993ac/README.en.md)
and availability of the signed package. The publisher charges for its
WHQL-signed driver and requires a restart. Keep the standard 10/10 split
for existing clients. Avoid overlapping input filters. Plan downtime to
remove the old driver using its installer, follow the replacement vendor's
installation instructions and test your applications with a fallback pointer
available. No signed binaries are supplied by this fork.
