# Front side button (Mouse 5 / XButton2): minimizes Minecraft while it's in front.
# Back side button (Mouse 4 / XButton1): brings Minecraft back up while it's minimized.
# Clicks the script acts on are kept from the game or app; otherwise both buttons work as normal.
# Start (hidden): powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File minecraft-side-button-minimize.ps1
# Stop:           powershell -NoProfile -ExecutionPolicy Bypass -File minecraft-side-button-minimize.ps1 -Stop
param([switch]$Stop)

if ($Stop) {
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
        Where-Object { $_.CommandLine -like '*minecraft-side-button-minimize.ps1*' -and $_.CommandLine -notlike '*-Stop*' } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
    return
}

# Only one copy at a time.
$created = $false
$mutex = New-Object System.Threading.Mutex($true, 'Local\MinecraftSideButtonMinimize', [ref]$created)
if (-not $created) { return }

Add-Type -ReferencedAssemblies System.Windows.Forms -TypeDefinition @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Forms;

public static class SideButtonMinimize {
    delegate IntPtr HookProc(int nCode, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll", SetLastError = true)] static extern IntPtr SetWindowsHookEx(int idHook, HookProc fn, IntPtr hMod, uint threadId);
    [DllImport("user32.dll")] static extern IntPtr CallNextHookEx(IntPtr hhk, int nCode, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr hWnd, StringBuilder text, int max);
    [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr hWnd, int nCmdShow);
    [DllImport("kernel32.dll")] static extern IntPtr GetModuleHandle(string name);
    delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumWindowsProc fn, IntPtr lParam);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr hWnd);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] static extern bool BringWindowToTop(IntPtr hWnd);
    [DllImport("user32.dll")] static extern bool AttachThreadInput(uint idAttach, uint idAttachTo, bool attach);
    [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();

    const int WH_MOUSE_LL = 14, WM_XBUTTONDOWN = 0x020B, WM_XBUTTONUP = 0x020C, SW_MINIMIZE = 6, SW_RESTORE = 9;
    const int XBUTTON1 = 1, XBUTTON2 = 2;  // back and front side buttons
    // Java Edition runs as javaw/java, Bedrock as Minecraft.Windows.
    static readonly string[] Games = { "javaw", "java", "Minecraft.Windows" };
    static readonly HookProc proc = Hook;  // keep a reference so the hook isn't garbage collected
    static int swallowUp;  // the button whose release to hide, 0 for none

    public static void Run() {
        if (SetWindowsHookEx(WH_MOUSE_LL, proc, GetModuleHandle(null), 0) == IntPtr.Zero)
            throw new Exception("Could not install the mouse hook (error " + Marshal.GetLastWin32Error() + ")");
        Application.Run();
    }

    static IntPtr Hook(int nCode, IntPtr wParam, IntPtr lParam) {
        if (nCode >= 0) {
            int msg = wParam.ToInt32();
            // MSLLHOOKSTRUCT.mouseData is at offset 8; its high word says which X button.
            int button = (Marshal.ReadInt32(lParam, 8) >> 16) & 0xFFFF;
            if (msg == WM_XBUTTONDOWN) {
                if (button == XBUTTON2) {
                    IntPtr hwnd = GetForegroundWindow();
                    if (IsMinecraft(hwnd)) {
                        ShowWindowAsync(hwnd, SW_MINIMIZE);
                        swallowUp = button;
                        return (IntPtr)1;
                    }
                } else if (button == XBUTTON1) {
                    IntPtr hwnd = FindMinimizedMinecraft();
                    if (hwnd != IntPtr.Zero) {
                        Restore(hwnd);
                        swallowUp = button;
                        return (IntPtr)1;
                    }
                }
            } else if (msg == WM_XBUTTONUP && swallowUp != 0 && button == swallowUp) {
                swallowUp = 0;
                return (IntPtr)1;
            }
        }
        return CallNextHookEx(IntPtr.Zero, nCode, wParam, lParam);
    }

    static IntPtr FindMinimizedMinecraft() {
        IntPtr found = IntPtr.Zero;
        EnumWindows((h, _) => {
            if (IsWindowVisible(h) && IsIconic(h) && IsMinecraft(h)) { found = h; return false; }
            return true;
        }, IntPtr.Zero);
        return found;
    }

    static void Restore(IntPtr hwnd) {
        ShowWindow(hwnd, SW_RESTORE);
        // Windows only lets the app you're using hand over focus, so borrow its input briefly.
        uint pid;
        uint fg = GetWindowThreadProcessId(GetForegroundWindow(), out pid);
        uint me = GetCurrentThreadId();
        bool attached = fg != 0 && fg != me && AttachThreadInput(me, fg, true);
        BringWindowToTop(hwnd);
        SetForegroundWindow(hwnd);
        if (attached) AttachThreadInput(me, fg, false);
    }

    static bool IsMinecraft(IntPtr hwnd) {
        var title = new StringBuilder(256);
        GetWindowText(hwnd, title, title.Capacity);
        if (!title.ToString().StartsWith("Minecraft")) return false;
        uint pid;
        GetWindowThreadProcessId(hwnd, out pid);
        try { return Array.IndexOf(Games, Process.GetProcessById((int)pid).ProcessName) >= 0; }
        catch { return false; }
    }
}
'@

[SideButtonMinimize]::Run()
