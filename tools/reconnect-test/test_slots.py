"""Exercise the optional backend's real assign/release code without a WDK or devices."""
import argparse
import hashlib
from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[2]
BRIDGE = ROOT / "optional" / "OpenInputBridge"
SOURCE = BRIDGE / "driver" / "common" / "slots.c"
REVIEWED = "a6febba135a0ca75b4cb03a84f738c2a02284eab72159e5ac73670b6b237a517"


def functions():
    if not SOURCE.is_file():
        raise SystemExit("Run git submodule update --init optional/OpenInputBridge first.")
    code = SOURCE.read_bytes().replace(b"\r\n", b"\n")
    if hashlib.sha256(code).hexdigest() != REVIEWED:
        raise SystemExit("Review the changed slots.c and the test shim before updating its hash.")
    source = code.decode("utf-8")
    # Keep upstream declarations and function bodies verbatim. Ignore kernel-only routines.
    begin = source.index("\nNTSTATUS\nOibSlotAssign(")
    middle = source.index("\nULONG\nOibGetConfiguredKeyboardSlotCount(", begin)
    release = source.index("\nVOID\nOibSlotRelease(", middle)
    end = source.index("\nNTSTATUS\nOibSlotAcquireFilterDevice(", release)
    return source[:source.index("\n//\n")] + source[begin:middle] + source[release:end]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cc", nargs="+", default=["cc"], help="C compiler, e.g. clang or zig cc")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        (folder / "assignment.inc").write_text(functions(), encoding="utf-8")
        exe = folder / "test-slots.exe"
        subprocess.run(
            [*args.cc, "-std=c11", "-Wall", "-Wextra", "-Werror",
             "-I", str(ROOT / "library"), "-I", str(folder),
             str(Path(__file__).with_name("reconnect.c")), "-o", str(exe)],
            check=True,
        )
        subprocess.run([str(exe)], check=True)
    print("PASS: 10000 dual-interface reconnects, wired arrivals, full table and slot reuse.")


if __name__ == "__main__":
    main()
