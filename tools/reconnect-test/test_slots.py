"""Run the fork's actual device-add, slot and cleanup functions against fake devices."""
import argparse
from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[2]
DRIVER = ROOT / "driver"


def functions(kind):
    source = (DRIVER / "common" / "slots.c").read_text(encoding="utf-8")
    begin = source.index("\nNTSTATUS\nOibSlotAssign(")
    middle = source.index("\nULONG\nOibGetConfiguredKeyboardSlotCount(", begin)
    release = source.index("\nVOID\nOibEvtDeviceRemoved(", middle)
    end = source.index("\nNTSTATUS\nOibSlotAcquireFilterDevice(", release)
    prefix, name = ("Mou", "mousefilter") if kind == "mouse" else ("Kbd", "kbdfilter")
    f = (DRIVER / kind / (name + ".c")).read_text(encoding="utf-8")
    start = f.index(f"\nNTSTATUS\nOib{prefix}EvtDeviceAdd(")
    stop = f.index(f"\nVOID\nOib{prefix}EvtInternalDeviceControl(", start)
    return (source[begin:middle] + source[release:end] + f[start:stop] +
            f"\n#define ADD_DEVICE Oib{prefix}EvtDeviceAdd\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cc", nargs="+", default=["cc"], help="e.g. clang, cl, zig cc")
    args = parser.parse_args()
    msvc = Path(args.cc[0]).stem.lower() == "cl"
    harness = Path(__file__).with_name("reconnect.c").resolve()
    for kind in ("mouse", "keyboard"):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            (folder / "assignment.inc").write_text(functions(kind), encoding="utf-8")
            exe = folder / "test-slots.exe"
            flags = (["/nologo", "/std:c11", "/W4", "/WX", "/utf-8", "/I", str(ROOT / "library"),
                      "/I", str(folder), str(harness), "/Fe:" + str(exe)] if msvc else
                     ["-std=c11", "-Wall", "-Wextra", "-Werror", "-I", str(ROOT / "library"),
                      "-I", str(folder), str(harness), "-o", str(exe)])
            subprocess.run([*args.cc, *flags], cwd=folder, check=True)
            subprocess.run([str(exe)], cwd=folder, check=True)
        print(f"PASS {kind}: 10000 dual-interface cycles, partial attach, late cleanup, full table.")


if __name__ == "__main__":
    main()
