using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text;
using Microsoft.Win32;

namespace MouseRecovery
{
    // Only device metadata is read. No input event registration or interception context.
    public static class WindowsMouse
    {
        const string MouseClass = "{4d36e96f-e325-11ce-bfc1-08002be10318}";
        const uint PresentClass = 0x300; // CM_GETIDLIST_FILTER_PRESENT | ..._CLASS
        const uint UpperFilters = 0x11;  // SPCRP_UPPERFILTERS
        const int BufferSize = 32768;

        [StructLayout(LayoutKind.Sequential)]
        struct PropertyKey { public Guid Format; public uint Id; }

        [StructLayout(LayoutKind.Sequential)]
        struct RawDevice { public IntPtr Handle; public uint Kind; }

        [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)]
        static extern uint CM_Get_Device_ID_ListW(string filter, [Out] char[] ids, uint chars, uint flags);
        [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)]
        static extern uint CM_Locate_DevNodeW(out uint node, string id, uint flags);
        [DllImport("cfgmgr32.dll")]
        static extern uint CM_Get_DevNode_Status(out uint state, out uint problem, uint node, uint flags);
        [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)]
        static extern uint CM_Get_DevNode_PropertyW(uint node, ref PropertyKey key, out uint type,
                                                  [Out] byte[] buffer, ref uint size, uint flags);
        [DllImport("user32.dll", SetLastError = true)]
        static extern uint GetRawInputDeviceList([Out] RawDevice[] devices, ref uint count, uint size);
        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern uint GetRawInputDeviceInfoW(IntPtr device, uint command, StringBuilder name, ref uint size);
        [DllImport("setupapi.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        static extern bool SetupDiSetClassRegistryPropertyW(ref Guid classGuid, uint property,
            byte[] data, uint length, IntPtr machine, IntPtr reserved);

        static void Check(uint cr)
        {
            if (cr != 0) throw new InvalidOperationException("Configuration Manager returned 0x" + cr.ToString("X"));
        }

        public static string[] Present()
        {
            var ids = new char[BufferSize];
            Check(CM_Get_Device_ID_ListW(MouseClass, ids, BufferSize, PresentClass));
            return new string(ids).Split(new char[] {'\0'}, StringSplitOptions.RemoveEmptyEntries);
        }

        public static bool NeedsRestart(string id)
        {
            uint node, state, problem;
            Check(CM_Locate_DevNodeW(out node, id, 0));
            Check(CM_Get_DevNode_Status(out state, out problem, node, 0));
            return (state & 0x100u) != 0; // DN_NEED_RESTART
        }

        public static string[] StartedStack(string id)
        {
            uint node, state, problem, type, size = BufferSize;
            Check(CM_Locate_DevNodeW(out node, id, 0));
            Check(CM_Get_DevNode_Status(out state, out problem, node, 0));
            if ((state & 8) == 0 || problem != 0) throw new InvalidOperationException("Mouse is not started cleanly.");
            var key = new PropertyKey { Format = new Guid("540b947e-8b40-45bc-a8a2-6a0b894cbda2"), Id = 14 };
            var bytes = new byte[BufferSize];
            Check(CM_Get_DevNode_PropertyW(node, ref key, out type, bytes, ref size, 0));
            if (type != 0x2012) throw new InvalidOperationException("Unexpected device stack property type.");
            return Encoding.Unicode.GetString(bytes, 0, (int)size).Split(new char[] {'\0'}, StringSplitOptions.RemoveEmptyEntries);
        }

        public static string[] RawMice()
        {
            uint count = 0, cb = (uint)Marshal.SizeOf(typeof(RawDevice));
            if (GetRawInputDeviceList(null, ref count, cb) == uint.MaxValue)
                throw new Win32Exception(Marshal.GetLastWin32Error());
            var entries = new RawDevice[count];
            uint n = GetRawInputDeviceList(entries, ref count, cb);
            if (n == uint.MaxValue) throw new Win32Exception(Marshal.GetLastWin32Error());
            var names = new List<string>();
            for (int i = 0; i < n; ++i)
            {
                if (entries[i].Kind != 0) continue;
                uint size = 2048;
                var text = new StringBuilder((int)size);
                if (GetRawInputDeviceInfoW(entries[i].Handle, 0x20000007, text, ref size) == uint.MaxValue)
                    throw new Win32Exception(Marshal.GetLastWin32Error());
                var path = text.ToString();
                if (path.Length < 5 || path.IndexOf("#{", StringComparison.Ordinal) < 5)
                    throw new InvalidOperationException("Cannot reliably identify a Raw Input mouse.");
                names.Add(path.Substring(4, path.IndexOf("#{", StringComparison.Ordinal) - 4).Replace('#', '\\'));
            }
            return names.ToArray();
        }

        public static string[] Filters()
        {
            using (var key = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Control\Class\" + MouseClass))
            {
                if (key == null || key.GetValueKind("UpperFilters") != RegistryValueKind.MultiString)
                    throw new InvalidOperationException("Unknown mouse class configuration.");
                return (string[])key.GetValue("UpperFilters");
            }
        }

        public static bool LegacyDriver()
        {
            using (var key = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Services\mouse"))
            {
                if (key == null || (int)key.GetValue("Type", 0) != 1) return false;
                string path = (string)key.GetValue("ImagePath", "");
                if (path != "" && !path.Equals(@"\SystemRoot\System32\drivers\mouse.sys", StringComparison.OrdinalIgnoreCase))
                    return false;
            }
            string file = Path.Combine(Environment.SystemDirectory, @"drivers\mouse.sys");
            if (!File.Exists(file)) return false;
            var info = FileVersionInfo.GetVersionInfo(file);
            return info.ProductName == "Interception" && info.CompanyName == "Oblita";
        }

        public static bool IsAdmin()
        {
            return new WindowsPrincipal(WindowsIdentity.GetCurrent()).IsInRole(WindowsBuiltInRole.Administrator);
        }

        // Accept only the two exact configurations supported here. Never remove mouclass.
        public static void SetLegacyMouse(bool enabled)
        {
            string from = enabled ? "mouclass" : "mouse,mouclass";
            string to = enabled ? "mouse,mouclass" : "mouclass";
            var current = Filters();
            if (current.Length != (enabled ? 1 : 2) ||
                !String.Equals(String.Join(",", current), from, StringComparison.Ordinal))
                throw new InvalidOperationException("Mouse class filters changed unexpectedly. Stopping.");
            Guid guid = new Guid(MouseClass);
            byte[] multi = Encoding.Unicode.GetBytes(to.Replace(',', '\0') + "\0\0");
            if (!SetupDiSetClassRegistryPropertyW(ref guid, UpperFilters, multi, (uint)multi.Length, IntPtr.Zero, IntPtr.Zero))
                throw new Win32Exception(Marshal.GetLastWin32Error());
        }
    }
}
