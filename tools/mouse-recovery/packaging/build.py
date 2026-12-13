"""Build a portable x64 release from the current checkout using the Windows .NET compiler."""
import argparse
from hashlib import sha256
import os
from pathlib import Path
import subprocess
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile

HERE = Path(__file__).resolve().parent
SRC = HERE.parent
VERSION = "0.1.0"
BASE = f"Interception-Mouse-Recovery-{VERSION}-win-x64"
SCRIPTS = ("MouseRecovery.ps1", "Recovery.ps1", "WindowsMouse.cs")
GUIDES = ("START HERE.txt", "README.md")


def run(*args, **kwargs):
    subprocess.run([str(x) for x in args], check=True, **kwargs)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True, help="directory for the ZIP and SHA-256 file")
    args = parser.parse_args()
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    windows = Path(os.environ["SystemRoot"])
    csc = windows / "Microsoft.NET/Framework64/v4.0.30319/csc.exe"
    shell = windows / "System32/WindowsPowerShell/v1.0/powershell.exe"
    if not csc.is_file() or not shell.is_file():
        raise SystemExit("Build on Windows x64 with .NET Framework 4.8 and Windows PowerShell.")
    run(shell, "-NoProfile", "-NonInteractive", "-File", SRC / "Test-Recovery.ps1")
    with tempfile.TemporaryDirectory(prefix="mouse-release-") as work:
        stage = Path(work)
        for name in SCRIPTS + GUIDES:
            source = (HERE if name == "START HERE.txt" else SRC) / name
            # One line-ending convention for both Windows and Git checkouts.
            contents = source.read_text(encoding="utf-8").replace("\n", "\r\n").encode("utf-8")
            (stage / name).write_bytes(contents)
        hashes = "".join(sha256((stage / name).read_bytes()).hexdigest() + "\n" for name in SCRIPTS)
        (stage / "hashes").write_bytes(hashes.encode("ascii"))
        run(csc, "/nologo", "/target:exe", "/platform:x64", "/optimize+", "/warnaserror+",
            "/out:MouseRecovery.exe", "/resource:hashes,Payload", HERE / "Launcher.cs", "WindowsMouse.cs",
            cwd=stage)
        package = stage / (BASE + ".zip")
        with ZipFile(package, "w", compression=ZIP_DEFLATED, compresslevel=9) as archive:
            for name in ("MouseRecovery.exe",) + GUIDES + SCRIPTS:
                archive.write(stage / name, name)
        # Check the final payload, including one complete simulated physical reconnect.
        extracted = stage / "extracted copy"
        with ZipFile(package) as archive:
            if archive.testzip() is not None:
                raise SystemExit("Failed ZIP CRC check")
            archive.extractall(extracted)
        run(shell, "-NoProfile", "-NonInteractive", "-File", HERE / "Test-Package.ps1", "-Folder", extracted)
        exe = extracted / "MouseRecovery.exe"

        def verify(expected, *params):
            result = subprocess.run([str(exe), *params], cwd=extracted,
                                    stdin=subprocess.DEVNULL, capture_output=True)
            if result.returncode not in expected:
                raise SystemExit(f"Launcher failed {params!r} with code {result.returncode}.\n"
                                 + result.stderr.decode(errors="replace"))
            return result

        verify({0, 4, 5}, "--check")
        verify({0, 4, 5})  # no prompt when input is redirected
        verify({2}, "--unknown")
        for script in SCRIPTS:
            path = extracted / script
            original = path.read_bytes()
            path.write_bytes(original + b" ")
            if b"differs from the release" not in verify({1}, "--check").stderr:
                raise SystemExit(f"Unexpected integrity error for {script}")
            path.unlink()
            verify({1}, "--check")
            path.write_bytes(original)
        verify({0, 4, 5}, "--check")
        print("PASS: extracted launcher, CLI handling, damaged and missing payloads")
        data = package.read_bytes()
        checksum = sha256(data).hexdigest()
        destination = out / package.name
        destination.write_bytes(data)
        (out / (package.name + ".sha256")).write_bytes((checksum + "  " + package.name + "\n").encode())
        print(destination)
        print("SHA256", checksum)


if __name__ == "__main__":
    main()
