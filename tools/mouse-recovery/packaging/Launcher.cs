using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Runtime.InteropServices;
using MouseRecovery;

[assembly: AssemblyTitle("Interception Mouse Recovery")]
[assembly: AssemblyDescription("On-demand USB receiver recovery for the Basilisk V3 Pro")]
[assembly: AssemblyProduct("Interception Mouse Recovery")]
[assembly: AssemblyVersion("0.1.0.0")]
[assembly: AssemblyFileVersion("0.1.0.0")]

internal static class Launcher
{
    const string Receiver = @"HID\VID_1532&PID_00AB&MI_00\";
    const string Wired = @"HID\VID_1532&PID_00AA&MI_00\";
    static readonly string Root = AppDomain.CurrentDomain.BaseDirectory;
    static readonly StringComparer Same = StringComparer.OrdinalIgnoreCase;

    [DllImport("kernel32.dll")]
    static extern uint WTSGetActiveConsoleSessionId();

    // Compare the files with hashes embedded at build time. Do not execute mixed versions.
    static void CheckFiles()
    {
        using (var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("Payload"))
        using (var reader = new StreamReader(stream, Encoding.ASCII))
        using (var sha = SHA256.Create())
        {
            foreach (string name in new[] {"MouseRecovery.ps1", "Recovery.ps1", "WindowsMouse.cs"})
            {
                string hash = BitConverter.ToString(sha.ComputeHash(File.ReadAllBytes(Path.Combine(Root, name)))).Replace("-", "");
                if (!Same.Equals(hash, reader.ReadLine()))
                    throw new InvalidDataException(name + " differs from the release. Extract a clean copy of the ZIP.");
            }
        }
    }

    static int RunPowerShell(string mode)
    {
        if (!WindowsMouse.IsAdmin()) {
            Console.WriteLine("Close this window and right-click MouseRecovery.exe > Run as administrator.");
            return 3;
        }
        if (Process.GetCurrentProcess().SessionId != WTSGetActiveConsoleSessionId())
            throw new InvalidOperationException("Run recovery at the local Windows console.");
        CheckFiles();
        string arguments;
        switch (mode) {
            case "R": arguments = "-UsbId 1532:00AB -Recover -PhysicalReconnect"; break;
            case "C": arguments = "-UsbId 1532:00AB -Recover -CableUsbId 1532:00AA"; break;
            case "T": arguments = "-RestoreRegistration"; break;
            default: throw new ArgumentException("Unknown action.");
        }
        var start = new ProcessStartInfo {
            FileName = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe"),
            UseShellExecute = false,
            WorkingDirectory = Environment.SystemDirectory,
            Arguments = "-NoLogo -NoProfile -File \"" + Path.Combine(Root, "MouseRecovery.ps1") + "\" " + arguments
        };
        using (var process = Process.Start(start)) {
            process.WaitForExit();
            return process.ExitCode;
        }
    }

    static bool Has(string[] values, string value)
    {
        return Array.Exists(values, s => Same.Equals(s, value));
    }

    static bool Matches(string id, string prefix)
    {
        return id.StartsWith(prefix, StringComparison.OrdinalIgnoreCase);
    }

    static int Main(string[] args)
    {
        bool interactive = args.Length == 0 && !Console.IsInputRedirected && !Console.IsOutputRedirected;
        try {
            if (args.Length != 0 && (args.Length != 1 || args[0] != "--check")) {
                Console.Error.WriteLine("Usage: MouseRecovery.exe [--check]");
                return 2;
            }
            Console.WriteLine("Interception Mouse Recovery  0.1.0    |    Basilisk V3 Pro");
            Console.WriteLine("----------------------------------------------------------");
            CheckFiles();
            string[] devices = WindowsMouse.Present();
            string[] raw = WindowsMouse.RawMice();
            string[] filters = WindowsMouse.Filters();
            string[] receivers = Array.FindAll(devices, item => Matches(item, Receiver));
            bool cable = Array.Exists(devices, item => Matches(item, Wired));
            bool cableVisible = Array.Exists(raw, item => Matches(item, Wired));
            bool legacy = WindowsMouse.LegacyDriver();
            Console.WriteLine("USB cable           " + (cableVisible ? "Visible in Raw Input" : cable ? "Detected" : "Disconnected"));
            Console.WriteLine("Mouse filters       " + String.Join(", ", filters));
            Console.WriteLine("Interception files  " + (legacy ? "Detected" : "Not identified"));
            if (filters.Length == 1 && filters[0] == "mouclass" && legacy) {
                Console.WriteLine("\nInterception is absent from the class list. This may be intentional.");
                if (!interactive) return 4;
                Console.WriteLine("Only after interrupted recovery, type T to review restoration. Enter exits.");
                return Same.Equals(Console.ReadLine(), "T") ? RunPowerShell("T") : 4;
            }
            if (receivers.Length != 1) {
                Console.WriteLine("Expected one compatible receiver. Found " + receivers.Length + ". No changes made.");
                return 4;
            }
            string id = receivers[0];
            string[] stack = WindowsMouse.StartedStack(id);
            bool active = Has(stack, @"\Driver\mouse");
            bool visible = Has(raw, id);
            bool backup = Array.Exists(raw, other => Has(devices, other) &&
                !Matches(other, @"HID\VID_1532&PID_00AB&") && !Matches(other, @"HID\VID_1532&PID_00AA&"));
            Console.WriteLine("Wireless mouse      " + (visible ? "Visible in Raw Input" : "Missing from Raw Input"));
            Console.WriteLine("Receiver filter     " + (active && legacy ? "Interception attached" : active ? "Unrecognized filter" : "No Interception filter"));
            Console.WriteLine("Other pointer       " + (backup ? "Detected" : "Not detected"));
            Console.WriteLine("Reboot flag         " + (WindowsMouse.NeedsRestart(id) ? "Set" : "Clear"));
            if (visible) {
                Console.WriteLine("\nWindows sees the mouse. Test movement and clicks. No changes made.");
                return 0;
            }
            if (!legacy || !active || !backup || filters.Length != 2 || filters[0] != "mouse" ||
                filters[1] != "mouclass" || !Has(stack, @"\Driver\HidUsb") || !Has(stack, @"\Driver\mouhid")) {
                Console.WriteLine("\nRecovery prerequisites are missing. No changes made.");
                return 4;
            }
            if (cable) {
                Console.WriteLine("\nDisconnect the cable from the mouse and check the receiver again.");
                return 4;
            }
            if (!interactive) {
                Console.WriteLine("\nRecovery may help. Read-only check completed.");
                return 5;
            }
            Console.WriteLine("\nConfirm the backup pointer works before continuing.");
            Console.WriteLine("R   Reconnect the receiver when prompted (recommended)");
            Console.WriteLine("C   Connect a data cable when prompted (experimental)");
            Console.Write("\nChoose R or C. Enter exits without changes. ");
            string choice = (Console.ReadLine() ?? "").Trim().ToUpperInvariant();
            return choice == "R" || choice == "C" ? RunPowerShell(choice) : 0;
        } catch (Exception ex) {
            Console.Error.WriteLine("\nStopped. " + ex.Message);
            return 1;
        } finally {
            if (interactive) {
                Console.Write("\nPress Enter to close. ");
                Console.ReadLine();
            }
        }
    }
}
