using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using Microsoft.Win32;

/// One physical screen, controlled over DDC/CI (the monitor's own backlight setting).
class Screen
{
    public string Name, Detail;
    public IntPtr Handle;
    public bool Supported, Closed;
    public uint Min, Max;
    public int Percent;
}

static class Monitors
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct PhysicalMonitor
    {
        public IntPtr Handle;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Description;
    }
    [StructLayout(LayoutKind.Sequential)] struct Rect { public int L, T, R, B; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct MonitorInfo
    {
        public int Size; public Rect Bounds, Work; public uint Flags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Device;
    }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct DisplayDevice
    {
        public int Size;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Name;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Text;
        public uint Flags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Id;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Key;
    }
    delegate bool EnumProc(IntPtr monitor, IntPtr dc, IntPtr rect, IntPtr data);

    [DllImport("user32.dll")] static extern bool EnumDisplayMonitors(IntPtr dc, IntPtr clip, EnumProc proc, IntPtr data);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool GetMonitorInfo(IntPtr m, ref MonitorInfo info);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplayDevices(string dev, uint i, ref DisplayDevice d, uint flags);
    [DllImport("dxva2.dll")] static extern bool GetNumberOfPhysicalMonitorsFromHMONITOR(IntPtr m, out uint n);
    [DllImport("dxva2.dll")] static extern bool GetPhysicalMonitorsFromHMONITOR(IntPtr m, uint n, [Out] PhysicalMonitor[] a);
    [DllImport("dxva2.dll")] static extern bool GetMonitorBrightness(IntPtr h, out uint min, out uint cur, out uint max);
    [DllImport("dxva2.dll")] static extern bool SetMonitorBrightness(IntPtr h, uint value);
    [DllImport("dxva2.dll")] static extern bool DestroyPhysicalMonitor(IntPtr h);

    public static List<Screen> Open()
    {
        var found = new List<Screen>();
        EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, delegate(IntPtr m, IntPtr dc, IntPtr r, IntPtr p)
        {
            var info = new MonitorInfo { Size = Marshal.SizeOf(typeof(MonitorInfo)) };
            if (!GetMonitorInfo(m, ref info)) return true;
            uint n;
            if (!GetNumberOfPhysicalMonitorsFromHMONITOR(m, out n) || n == 0) return true;
            var physical = new PhysicalMonitor[n];
            if (!GetPhysicalMonitorsFromHMONITOR(m, n, physical)) return true;
            for (uint i = 0; i < n; i++)
            {
                var s = new Screen
                {
                    Handle = physical[i].Handle,
                    Name = EdidName(info.Device, i) ?? physical[i].Description,
                    Detail = ((info.Flags & 1) != 0 ? "Main screen, " : "") +
                             (info.Bounds.R - info.Bounds.L) + " × " + (info.Bounds.B - info.Bounds.T)
                };
                Read(s);
                found.Add(s);
            }
            return true;
        }, IntPtr.Zero);
        return found;
    }

    // Monitors sometimes miss a DDC/CI message, so reads and writes are retried.
    static void Read(Screen s)
    {
        for (int i = 0; i < 4; i++)
        {
            uint min, cur, max;
            if (GetMonitorBrightness(s.Handle, out min, out cur, out max) && max > min)
            {
                s.Min = min; s.Max = max; s.Supported = true;
                s.Percent = (int)Math.Round((cur - min) * 100.0 / (max - min));
                return;
            }
            Thread.Sleep(100);
        }
    }

    public static bool Write(Screen s, int percent)
    {
        uint raw = Raw(s, percent);
        for (int i = 0; i < 3; i++)
        {
            bool ok = SetMonitorBrightness(s.Handle, raw);
            Thread.Sleep(50); // DDC/CI needs a pause between commands
            if (ok) return true;
        }
        return false;
    }

    // A screen can accept a command and still ignore it, so check the level and resend if needed.
    public static bool Confirm(Screen s, int percent)
    {
        for (int i = 0; i < 4; i++)
        {
            uint min, cur, max;
            Thread.Sleep(100);
            if (GetMonitorBrightness(s.Handle, out min, out cur, out max) && cur == Raw(s, percent)) return true;
            Write(s, percent);
        }
        return false;
    }

    static uint Raw(Screen s, int percent) { return s.Min + (uint)Math.Round((s.Max - s.Min) * percent / 100.0); }

    public static void Close(Screen s)
    {
        s.Closed = true;
        DestroyPhysicalMonitor(s.Handle);
    }

    // Windows reports most screens as "Generic PnP Monitor"; the model name is in the EDID.
    static string EdidName(string adapter, uint index)
    {
        var d = new DisplayDevice { Size = Marshal.SizeOf(typeof(DisplayDevice)) };
        if (!EnumDisplayDevices(adapter, index, ref d, 1)) return null;
        var parts = (d.Id ?? "").Split('#'); // \\?\DISPLAY#MODEL#INSTANCE#{guid}
        if (parts.Length < 3) return null;
        using (var key = Registry.LocalMachine.OpenSubKey(
            @"SYSTEM\CurrentControlSet\Enum\DISPLAY\" + parts[1] + "\\" + parts[2] + @"\Device Parameters"))
        {
            var edid = key == null ? null : key.GetValue("EDID") as byte[];
            if (edid == null || edid.Length < 128) return null;
            for (int o = 54; o <= 108; o += 18)
                if (edid[o] == 0 && edid[o + 1] == 0 && edid[o + 3] == 0xFC)
                {
                    var name = Encoding.ASCII.GetString(edid, o + 5, 13).Split('\n')[0].Trim();
                    return name.Length > 0 ? name : null;
                }
        }
        return null;
    }
}
