using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows.Forms;

// The native top-level window of the packaged Dwell Manager.
// No subclass hooks into another application, no global shell changes.
public sealed class DwellMainForm : Form
{
    private const int WM_GETICON = 0x007F, WM_SETICON = 0x0080;
    private const int WM_DPICHANGED = 0x02E0;
    private const int ICON_SMALL = 0, ICON_BIG = 1, ICON_SMALL2 = 2;
    private const int SM_CXICON = 11, SM_CXSMICON = 49;
    private const uint IMAGE_ICON = 1;
    // Roslyn's generated native RT_GROUP_ICON, verified by the PE resource test.
    private const int ExecutableIconResource = 32512;
    private const int GCLP_HICON = -14, GCLP_HICONSM = -34, GCL_STYLE = -26;
    private const int CS_GLOBALCLASS = 0x4000;
    private const uint GW_OWNER = 4, GA_ROOTOWNER = 3;
    private const int GWL_EXSTYLE = -20;
    private const long WS_EX_APPWINDOW = 0x40000L, WS_EX_TOOLWINDOW = 0x80L;

    private readonly Icon artwork;
    private readonly Dictionary<int, IntPtr> icons = new Dictionary<int, IntPtr>();
    private IntPtr classWindow, originalLargeClassIcon, originalSmallClassIcon;
    private IntPtr installedLargeClassIcon, installedSmallClassIcon;
    private bool classRestoreUncertain, released;
    private IntPtr smallIcon, largeIcon;

    public DwellMainForm(Icon icon)
    {
        if (icon == null) throw new ArgumentNullException("icon");
        artwork = icon;
        Icon = artwork;
        ShowIcon = true;
        ShowInTaskbar = true;
    }

    // A real, unowned main form. Modal windows belong beneath this one.
    public static void RunMainWindow(Form form)
    {
        if (form == null || !form.TopLevel || form.Owner != null || form.Modal)
            throw new InvalidOperationException("Dwell Manager requires an unowned top-level main window.");
        Application.Run(form);
    }

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        if (artwork != null && !released) ApplyWindowIcons();
    }

    protected override void OnShown(EventArgs e)
    {
        if (artwork != null && !released) ApplyWindowIcons();
        base.OnShown(e);
    }

    protected override void DestroyHandle()
    {
        // The class icon is local to the app's WinForms class. Return the
        // original values before destroying/recreating this HWND.
        RestoreClassIcons();
        base.DestroyHandle();
    }

    protected override void Dispose(bool disposing)
    {
        base.Dispose(disposing);
        if (!disposing || released || icons == null) return;
        released = true;
        // Never free an HICON if a failed native restoration may still leave
        // it on a window class. In that rare case the process owns it to exit.
        if (!classRestoreUncertain)
            foreach (IntPtr handle in icons.Values) if (handle != IntPtr.Zero) DestroyIcon(handle);
        icons.Clear();
    }

    protected override void WndProc(ref Message m)
    {
        if (!released && artwork != null && m.Msg == WM_GETICON)
        {
            long kindValue = m.WParam.ToInt64();
            if (kindValue == ICON_SMALL || kindValue == ICON_BIG || kindValue == ICON_SMALL2)
            {
                int kind = (int)kindValue;
                long request = m.LParam.ToInt64();
                uint dpi = request >= 72 && request <= 768 ? (uint)request : WindowDpi(m.HWnd);
                m.Result = IconFor(kind, dpi);
                return;
            }
        }
        base.WndProc(ref m);
        if (!released && artwork != null && m.Msg == WM_DPICHANGED && IsHandleCreated)
            ApplyWindowIcons();
    }

    internal static int ClosestArtworkSize(int target)
    {
        int best = 16;
        foreach (int n in new[] { 16, 20, 24, 32, 40, 48, 64, 96, 128, 256 })
            if (Math.Abs((long)n-target) < Math.Abs((long)best-target) ||
                (Math.Abs((long)n-target) == Math.Abs((long)best-target) && n > best)) best = n;
        return best;
    }

    private static uint WindowDpi(IntPtr window)
    {
        uint dpi = 96;
        if (window != IntPtr.Zero)
            try { uint actual=GetDpiForWindow(window); if(actual >=72 && actual <= 768) dpi=actual; }
            catch (EntryPointNotFoundException) { }
        return dpi;
    }

    private IntPtr IconFor(int kind, uint dpi)
    {
        int metric = kind == ICON_BIG ? SM_CXICON : SM_CXSMICON;
        int size;
        try { size = GetSystemMetricsForDpi(metric, dpi); }
        catch (EntryPointNotFoundException) { size = GetSystemMetrics(metric); }
        int n = ClosestArtworkSize(size);
        IntPtr existing;
        if (icons.TryGetValue(n, out existing)) return existing;
        // Load from our own executing PE, not a temporary script or application
        // association. The resource is a native bitmap icon group, no stream.
        IntPtr module = GetModuleHandleW(null);
        IntPtr h = LoadImageW(module, new IntPtr(ExecutableIconResource), IMAGE_ICON, n, n, 0);
        if (h == IntPtr.Zero)
        {
            // An explicitly owned copy of the same managed embedded artwork.
            using (var resized = new Icon(artwork, n, n))
                h = CopyIcon(resized.Handle);
        }
        // The normal managed form icon remains alive in the EXE host for the
        // entire message loop. If Windows cannot allocate a separate native
        // copy, use that borrowed icon rather than failing to open the app.
        if (h == IntPtr.Zero) return artwork.Handle;
        icons.Add(n, h);
        return h;
    }

    private void ApplyWindowIcons()
    {
        if (!IsHandleCreated || released) return;
        IntPtr window = Handle;
        uint dpi = WindowDpi(window);
        smallIcon = IconFor(ICON_SMALL, dpi);
        largeIcon = IconFor(ICON_BIG, dpi);
        // Associate both sizes explicitly with the real HWND. WM_GETICON also
        // answers SMALL2 and requested-DPI requests above, before first show.
        SendMessageW(window, WM_SETICON, new IntPtr(ICON_BIG), largeIcon);
        SendMessageW(window, WM_SETICON, new IntPtr(ICON_SMALL), smallIcon);
        ApplyClassIconFallback(window);
    }

    private void ApplyClassIconFallback(IntPtr window)
    {
        uint pid;
        GetWindowThreadProcessId(window, out pid);
        // The class fallback is only used for the class of our own HWND and
        // only if it is an app-local class, never a global/common window class.
        if (pid != (uint)Process.GetCurrentProcess().Id ||
            (GetClassLongPtrW(window, GCL_STYLE).ToInt64() & CS_GLOBALCLASS) != 0) return;
        if (classWindow != window)
        {
            if (classWindow != IntPtr.Zero) RestoreClassIcons();
            classWindow = window;
            originalLargeClassIcon = GetClassLongPtrW(window, GCLP_HICON);
            originalSmallClassIcon = GetClassLongPtrW(window, GCLP_HICONSM);
        }
        if (SetLocalClassValue(window, GCLP_HICON, largeIcon)) installedLargeClassIcon = largeIcon;
        else classRestoreUncertain = true;
        if (SetLocalClassValue(window, GCLP_HICONSM, smallIcon)) installedSmallClassIcon = smallIcon;
        else classRestoreUncertain = true;
    }

    private static bool SetLocalClassValue(IntPtr window, int index, IntPtr value)
    {
        SetLastError(0);
        SetClassLongPtrW(window, index, value);
        return Marshal.GetLastWin32Error() == 0 && GetClassLongPtrW(window, index) == value;
    }

    private void RestoreClassIcons()
    {
        if (classWindow == IntPtr.Zero) return;
        if (!IsWindow(classWindow))
        {
            if (installedLargeClassIcon != IntPtr.Zero || installedSmallClassIcon != IntPtr.Zero)
                classRestoreUncertain = true;
        }
        else
        {
            // Capture both decisions first: assigning the old large icon can
            // cause Windows to synthesize a small one before we restore it.
            bool restoreLarge = installedLargeClassIcon != IntPtr.Zero &&
                GetClassLongPtrW(classWindow, GCLP_HICON) == installedLargeClassIcon;
            bool restoreSmall = installedSmallClassIcon != IntPtr.Zero &&
                GetClassLongPtrW(classWindow, GCLP_HICONSM) == installedSmallClassIcon;
            if (restoreLarge && !SetLocalClassValue(classWindow, GCLP_HICON, originalLargeClassIcon))
                classRestoreUncertain = true;
            if (restoreSmall && !SetLocalClassValue(classWindow, GCLP_HICONSM, originalSmallClassIcon))
                classRestoreUncertain = true;
        }
        classWindow = installedLargeClassIcon = installedSmallClassIcon = IntPtr.Zero;
    }

    // Existing diagnostic log receives factual native ownership and icon
    // information; it does not expose handles or the user's paths.
    public string NativeWindowIconStatus()
    {
        if (!IsHandleCreated) return "Main window handle not ready";
        uint pid;
        GetWindowThreadProcessId(Handle, out pid);
        bool own = pid == (uint)Process.GetCurrentProcess().Id;
        bool root = GetWindow(Handle, GW_OWNER) == IntPtr.Zero && GetAncestor(Handle, GA_ROOTOWNER) == Handle;
        long style = GetWindowLongPtrW(Handle, GWL_EXSTYLE).ToInt64();
        bool taskbar = (style & WS_EX_APPWINDOW) != 0 && (style & WS_EX_TOOLWINDOW) == 0;
        bool small = smallIcon != IntPtr.Zero && SendMessageW(Handle, WM_GETICON, new IntPtr(ICON_SMALL), IntPtr.Zero) == smallIcon;
        bool large = largeIcon != IntPtr.Zero && SendMessageW(Handle, WM_GETICON, new IntPtr(ICON_BIG), IntPtr.Zero) == largeIcon;
        bool small2 = smallIcon != IntPtr.Zero && SendMessageW(Handle, WM_GETICON, new IntPtr(ICON_SMALL2), IntPtr.Zero) == smallIcon;
        bool cls = GetClassLongPtrW(Handle, GCLP_HICON) == largeIcon &&
            GetClassLongPtrW(Handle, GCLP_HICONSM) == smallIcon;
        return String.Format("Main icon: host={0}; unowned={1}; taskbar={2}; small={3}; large={4}; small2={5}; class={6}",
            own, root, taskbar, small, large, small2, cls);
    }

    internal void VerifyNativeRoot()
    {
        string status = NativeWindowIconStatus();
        if (Modal || !TopLevel || !status.Contains("host=True; unowned=True; taskbar=True; small=True; large=True; small2=True"))
            throw new InvalidDataException(status + "; expected the actual unowned taskbar main window.");
    }

    internal void RecreateForIconCheck()
    {
        RecreateHandle();
        ApplyWindowIcons();
    }

    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
    private static extern IntPtr GetModuleHandleW(string name);
    [DllImport("kernel32.dll", ExactSpelling=true)] private static extern void SetLastError(uint error);
    [DllImport("user32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
    private static extern IntPtr LoadImageW(IntPtr instance, IntPtr name, uint type, int cx, int cy, uint flags);
    [DllImport("user32.dll", ExactSpelling=true)] private static extern IntPtr CopyIcon(IntPtr icon);
    [DllImport("user32.dll", ExactSpelling=true)] private static extern bool DestroyIcon(IntPtr icon);
    [DllImport("user32.dll", ExactSpelling=true)] private static extern uint GetDpiForWindow(IntPtr window);
    [DllImport("user32.dll", ExactSpelling=true)] private static extern int GetSystemMetricsForDpi(int metric, uint dpi);
    [DllImport("user32.dll", ExactSpelling=true)] private static extern int GetSystemMetrics(int metric);
    [DllImport("user32.dll", ExactSpelling=true)] private static extern IntPtr SendMessageW(IntPtr window, int message, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll", ExactSpelling=true)] private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    [DllImport("user32.dll", ExactSpelling=true)] private static extern IntPtr GetWindow(IntPtr hwnd, uint command);
    [DllImport("user32.dll", ExactSpelling=true)] private static extern IntPtr GetAncestor(IntPtr hwnd, uint flags);
    [DllImport("user32.dll", ExactSpelling=true)] private static extern IntPtr GetWindowLongPtrW(IntPtr hwnd, int index);
    [DllImport("user32.dll", ExactSpelling=true)] private static extern IntPtr GetClassLongPtrW(IntPtr hwnd, int index);
    [DllImport("user32.dll", ExactSpelling=true, SetLastError=true)] private static extern IntPtr SetClassLongPtrW(IntPtr hwnd, int index, IntPtr value);
    [DllImport("user32.dll", ExactSpelling=true)] private static extern bool IsWindow(IntPtr hwnd);
}
