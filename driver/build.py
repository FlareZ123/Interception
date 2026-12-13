"""Build unsigned x64 Windows 11 KMDF research packages. Never touches live devices."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent
KIT = Path(os.environ["WindowsSdkDir"])
SDK = os.environ.get("OIB_KIT_VERSION", "10.0.26100.0")
WDF = "1.33"
BIN = KIT / "bin" / SDK
KM = KIT / "Include" / SDK
LIB = KIT / "Lib" / SDK / "km" / "x64"
INFVERIF = KIT / "Tools" / SDK / "x64" / "InfVerif.exe"


def run(*args, cwd):
    subprocess.run(args, cwd=cwd, check=True)


def build(out, kind, name, source):
    src = ROOT / kind
    common = ROOT / "common"
    pkg = out / kind
    pkg.mkdir()
    with tempfile.TemporaryDirectory(dir=out) as tmp:
        includes = [common, src, KM / "km" / "crt", KM / "km", KM / "shared",
                    KIT / "Include" / "wdf" / "kmdf" / WDF]
        defines = ["_AMD64_", "AMD64", "_WIN64", "NDEBUG", "WINNT=1",
                   "WINVER=0x0A00", "_WIN32_WINNT=0x0A00", "NTDDI_VERSION=0x0A00000C",
                   "KMDF_VERSION_MAJOR=1", "KMDF_VERSION_MINOR=33", "OIB_BUILD_" + kind.upper()]
        run("cl.exe", "/nologo", "/c", "/kernel", "/Zp8", "/Zl", "/GS", "/guard:cf",
            "/O2", "/Oi", "/W4", "/WX", "/utf-8", "/Brepro",
            *("/D" + d for d in defines), *("/I" + str(d) for d in includes[:2]),
            "/X", "/external:W0", *("/external:I" + str(d) for d in includes[2:]),
            "/external:I" + os.environ["VCToolsInstallDir"] + "include",
            # KMDF embeds __FILE__ in reference tracking. Keep checkout paths private.
            "/Fo" + str(tmp) + os.sep, "common/driver.c", "common/slots.c", "common/ioctl.c",
            kind + "/" + source + ".c", cwd=ROOT)
        run(BIN / "x64" / "rc.exe", "/nologo", "/fo", name + ".res",
            src / (name + ".rc"), cwd=tmp)
        run("link.exe", "/nologo", "/WX", "/driver", "/kernel", "/machine:x64",
            "/subsystem:native,10.00", "/entry:FxDriverEntry", "/nodefaultlib",
            "/dynamicbase", "/nxcompat", "/guard:cf", "/integritycheck", "/Brepro",
            "/opt:ref", "/opt:icf", "/merge:_TEXT=.text", "/merge:_PAGE=PAGE",
            "/out:" + str(pkg / (name + ".sys")), "/libpath:" + str(LIB),
            "/libpath:" + str(KIT / "Lib" / "wdf" / "kmdf" / "x64" / WDF),
            "driver.obj", "slots.obj", "ioctl.obj", source + ".obj", name + ".res",
            "WdfDriverEntry.lib", "WdfLdr.lib", "ntoskrnl.lib", "hal.lib", "wmilib.lib",
            "ntstrsafe.lib", "BufferOverflowFastFailK.lib", cwd=tmp)
        image = (pkg / (name + ".sys")).read_bytes()
        for encoding in ("utf-8", "utf-16-le"):
            if str(ROOT).encode(encoding).lower() in image.lower():
                raise SystemExit("Local checkout path embedded in driver image")
        inf = pkg / (name + ".inf")
        shutil.copyfile(src / (name + ".inx"), inf)
        run(BIN / "x64" / "stampinf.exe", "-f", inf, "-a", "amd64", "-d",
            "12/01/2026", "-v", "1.3.0.1", cwd=tmp)
        run(INFVERIF, "/w", inf, cwd=tmp)
        ddi = KIT / "build" / SDK / "universalDDIs" / "x64"
        run(BIN / "x64" / "ApiValidator.exe", "-BinaryPath:" + str(pkg / (name + ".sys")),
            "-SupportedApiXmlFiles:" + str(ddi / "UniversalDDIs.xml"),
            "-ModuleWhiteListXmlFiles:" + str(ddi / "ModuleWhitelist.xml"), cwd=tmp)
        run(BIN / "x86" / "Inf2Cat.exe", "/driver:" + str(pkg),
            "/os:10_NI_X64,10_GE_X64", cwd=tmp)
        if not (pkg / (name + ".cat")).is_file():
            raise SystemExit("Inf2Cat did not produce the expected catalog.")


def main():
    if len(sys.argv) > 2:
        raise SystemExit("Usage: build.cmd [new-output-directory]")
    out = Path(sys.argv[1]).resolve() if len(sys.argv) == 2 else ROOT / "out" / "unsigned"
    if out.exists():
        raise SystemExit(f"Use a new output directory to avoid mixing builds: {out}")
    if not (LIB / "ntoskrnl.lib").is_file() or not INFVERIF.is_file():
        raise SystemExit(f"Install the x64 WDK and SDK {SDK} before building.")
    out.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as tmp:
        run(sys.executable, "-B", ROOT.parent / "tools" / "reconnect-test" / "test_slots.py",
            "--cc", "cl", cwd=tmp)
        work = Path(tmp) / "unsigned"
        work.mkdir()
        build(work, "mouse", "oib_mou", "mousefilter")
        build(work, "keyboard", "oib_kbd", "kbdfilter")
        shutil.copyfile(ROOT / "LICENSE", work / "LICENSE")
        (work / "UNSIGNED-DO-NOT-INSTALL.txt").write_text(
            "Development output only. These packages have no trusted signatures.\n"
            "Do not register unsigned class filters or change driver security settings.\n"
            "Review driver/README.md in the corresponding source before testing.\n", encoding="ascii")
        work.rename(out)
    print(f"Unsigned development packages only. No installation performed. Output: {out}")


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        raise SystemExit(f"{error.cmd[0]} failed with exit code {error.returncode}") from None
