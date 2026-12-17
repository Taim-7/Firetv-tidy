using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Management.Automation;
using System.Management.Automation.Runspaces;
using System.Reflection;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Windows.Forms;

[assembly: AssemblyTitle("Fire TV Tidy")]
[assembly: AssemblyDescription("Fire TV setup, preview and recovery")]
[assembly: AssemblyProduct("Fire TV Tidy")]
[assembly: AssemblyVersion("2.16.0.0")]
[assembly: AssemblyFileVersion("2.16.0.0")]

internal static class Program
{
    private const string AppTitle = "Fire TV Tidy";
    private static readonly UTF8Encoding Utf8 = new UTF8Encoding(false);
    private const int WM_GETICON = 0x007f;

    [DllImport("shell32.dll", EntryPoint = "ExtractIconExW", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    private static extern uint ExtractShellLargeIcon(string path, int index, out IntPtr large, IntPtr small, uint count);
    [DllImport("shell32.dll", EntryPoint = "ExtractIconExW", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    private static extern uint ExtractShellSmallIcon(string path, int index, IntPtr large, out IntPtr small, uint count);
    [DllImport("user32.dll", ExactSpelling = true)]
    private static extern IntPtr SendMessageW(IntPtr window, int message, IntPtr param, IntPtr dpi);
    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool DestroyIcon(IntPtr handle);

    [STAThread]
    private static int Main(string[] args)
    {
        bool startupCheck = args.Length >= 1 && args[0] == "--startup-check";
        bool verifyPackage = args.Length >= 1 && args[0] == "--verify-package";
        bool registrationCheck = args.Length >= 1 && args[0] == "--verify-start-menu";
        bool check = startupCheck || verifyPackage || registrationCheck;
        string output = check && args.Length == 2 ? args[1] : null;
        if (args.Length != 0 && !(check && args.Length <= 2))
        {
            MessageBox.Show("Open FireTV-Tidy.exe with no arguments to use the app.", AppTitle,
                MessageBoxButtons.OK, MessageBoxIcon.Information);
            return 2;
        }

        string runtime = null;
        Mutex session = null;
        bool ownsSession = false;
        string stage = "initializing the host";
        try
        {
            if (!check)
            {
                session = new Mutex(false, @"Local\FireTVTidy.Profile");
                try { ownsSession = session.WaitOne(0); }
                catch (AbandonedMutexException) { ownsSession = true; }
                if (!ownsSession)
                {
                    MessageBox.Show("Fire TV Tidy is already open in this Windows session.", AppTitle,
                        MessageBoxButtons.OK, MessageBoxIcon.Information);
                    return 3;
                }
            }

            if (!verifyPackage)
            {
                stage = "assigning the Windows app identity";
                bool identified = StartMenuRegistration.TrySetProcessAppId();
                if ((registrationCheck || startupCheck) && !identified)
                    throw new IOException("Windows could not set the Fire TV Tidy AppUserModelID.");
            }
            stage = "checking the embedded package checksum";
            byte[] payload = ReadPackagedAssets();
            stage = "preparing an isolated runtime folder";
            string runtimeParent = check
                ? Path.GetTempPath()
                : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                    "FireTV-Tidy", "Runtime");
            if (!Path.IsPathRooted(runtimeParent)) throw new IOException("Windows did not provide a local app folder.");
            Directory.CreateDirectory(runtimeParent);
            if ((File.GetAttributes(runtimeParent) & FileAttributes.ReparsePoint) != 0)
                throw new IOException("The runtime folder points to a different location.");
            runtime = Path.Combine(runtimeParent, "FireTV-Tidy-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(runtime);
            stage = "extracting the bundled app files";
            ExtractAssets(payload, runtime);
            if (verifyPackage)
            {
                stage = "extracting the large and small Windows shell icons";
                VerifyShellIcon();
                stage = "writing the package-check result";
                if (output != null) WriteCheckResult(output, "Windows package check passed: bundled files verified; large and small shell icons match.");
                return 0;
            }

            if (registrationCheck)
            {
                stage = "testing registration in a temporary Windows Start folder";
                string registration = StartMenuRegistration.CheckInIsolatedFolder(runtime);
                if (output != null) WriteCheckResult(output, registration);
                return 0;
            }

            stage = "starting the Windows PowerShell GUI and checking its window controls";
            string result = RunInterface(runtime, startupCheck);
            stage = "writing the startup-check result";
            if (startupCheck && output != null) WriteCheckResult(output, result);
            return 0;
        }
        catch (Exception ex)
        {
            string problem = ex.GetBaseException().Message;
            if (check)
            {
                string failure = "FAILED " + args[0] + " while " + stage + ": " + ex;
                if (output != null)
                {
                    try { WriteCheckResult(output, failure); }
                    catch (IOException) { }
                    catch (UnauthorizedAccessException) { }
                }
                Console.Error.WriteLine(failure);
                return 1;
            }
            MessageBox.Show("Fire TV Tidy could not open.\r\n\r\n" + problem +
                "\r\n\r\nIt needs Windows PowerShell 5.1 and .NET Framework 4.8. " +
                "The app does not change Windows script policy. No TV setup runs at launch.", AppTitle,
                MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
        finally
        {
            if (runtime != null)
            {
                try { Directory.Delete(runtime, true); }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
            if (ownsSession) session.ReleaseMutex();
            if (session != null) session.Dispose();
        }
    }

    private static byte[] ReadPackagedAssets()
    {
        var assembly = Assembly.GetExecutingAssembly();
        using (Stream source = assembly.GetManifestResourceStream("FireTVTidy.AppAssets.zip"))
        using (var destination = new MemoryStream())
        {
            if (source == null || source.Length < 1 || source.Length > 2 * 1024 * 1024)
                throw new InvalidDataException("The app files embedded in the executable were not found.");
            source.CopyTo(destination);
            byte[] bytes = destination.ToArray();
            using (var sha = SHA256.Create())
            {
                string actual = BitConverter.ToString(sha.ComputeHash(bytes)).Replace("-", "").ToLowerInvariant();
                if (!String.Equals(actual, PayloadIdentity.Sha256, StringComparison.Ordinal))
                    throw new InvalidDataException("The app files embedded in the executable did not pass verification.");
            }
            return bytes;
        }
    }

    private static void ExtractAssets(byte[] payload, string root)
    {
        string[] prefixes = { "App/", "Licences/" };
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        using (var stream = new MemoryStream(payload, false))
        using (var assets = new ZipArchive(stream, ZipArchiveMode.Read))
        {
            if (assets.Entries.Count != PayloadIdentity.Files)
                throw new InvalidDataException("The app file count did not pass verification.");
            foreach (ZipArchiveEntry file in assets.Entries)
            {
                string folder = prefixes.SingleOrDefault(prefix => file.FullName.StartsWith(prefix, StringComparison.Ordinal));
                if (folder == null || file.FullName != folder + file.Name ||
                    !System.Text.RegularExpressions.Regex.IsMatch(file.Name,
                        folder == "App/" ? @"\A[A-Za-z0-9-]+\.(?:ps1|json)\z" : @"\A[A-Za-z0-9-]+\.txt\z") ||
                    !seen.Add(file.FullName) || file.Length < 1 || file.Length > 512 * 1024)
                    throw new InvalidDataException("An embedded app file did not pass verification.");
                string targetFolder = Path.Combine(root, folder.TrimEnd('/'));
                Directory.CreateDirectory(targetFolder);
                using (Stream input = file.Open())
                using (var target = new FileStream(Path.Combine(targetFolder, file.Name),
                    FileMode.CreateNew, FileAccess.Write, FileShare.None))
                {
                    input.CopyTo(target);
                    if (target.Length != file.Length)
                        throw new InvalidDataException("An embedded app file could not be read completely.");
                }
            }
        }
    }

    [MethodImpl(MethodImplOptions.NoInlining)]
    private static string RunInterface(string root, bool check)
    {
        InitialSessionState state = InitialSessionState.CreateDefault();
        // Use the installed Windows host and leave execution policy unchanged.
        using (Stream iconData = OpenWindowIcon())
        using (var icon = new Icon(iconData, SystemInformation.IconSize))
        using (Runspace session = RunspaceFactory.CreateRunspace(state))
        using (PowerShell shell = PowerShell.Create())
        {
            session.ApartmentState = ApartmentState.STA;
            session.ThreadOptions = PSThreadOptions.UseCurrentThread;
            session.Open();
            shell.Runspace = session;
            shell.AddCommand(Path.Combine(root, "App", "FireTV-Tidy.ps1"));
            shell.AddParameter("Packaged", true);
            shell.AddParameter("WindowIcon", icon);
            if (!check) shell.AddParameter("ManageStartMenu", new Func<string, string>(StartMenuRegistration.ForCurrentUser));
            if (check)
            {
                shell.AddParameter("StartupCheck", true);
                shell.AddParameter("StartupDataRoot", Path.Combine(root, "TestProfile"));
                shell.AddParameter("VerifyWindowIcon", new Func<Form, string>(VerifyWindowIcon));
            }
            var output = shell.Invoke();
            if (shell.HadErrors)
                throw new InvalidOperationException(shell.Streams.Error[0].ToString());
            string result = String.Join(Environment.NewLine, output.Select(item => item.ToString()));
            if (check && result.IndexOf("Windows startup check passed", StringComparison.Ordinal) < 0)
                throw new InvalidOperationException("No completed startup check was returned.");
            return result;
        }
    }

    private static Stream OpenWindowIcon()
    {
        Stream stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("FireTVTidy.Window.ico");
        if (stream == null) throw new InvalidDataException("The Fire TV Tidy window icon is missing.");
        return stream;
    }

    private static void VerifyShellIcon()
    {
        string path = Assembly.GetExecutingAssembly().Location;
        IntPtr large = IntPtr.Zero, small = IntPtr.Zero;
        try
        {
            // Ask for one size per call: a call that fills both sizes can report two icons.
            uint count = ExtractShellLargeIcon(path, 0, out large, IntPtr.Zero, 1);
            CheckShellExtraction(count, large, "large", Marshal.GetLastWin32Error());
            count = ExtractShellSmallIcon(path, 0, IntPtr.Zero, out small, 1);
            CheckShellExtraction(count, small, "small", Marshal.GetLastWin32Error());
            VerifyIconHandle(large, "Shell large");
            VerifyIconHandle(small, "Shell small");
        }
        finally
        {
            if (large != IntPtr.Zero) DestroyIcon(large);
            if (small != IntPtr.Zero && small != large) DestroyIcon(small);
        }
    }

    private static void CheckShellExtraction(uint count, IntPtr handle, string size, int error)
    {
        if (count == 1 && handle != IntPtr.Zero) return;
        string status = count == UInt32.MaxValue ? "Win32 error " + error : "returned " + count + " icon(s)";
        throw new InvalidDataException("Windows could not extract the " + size + " executable icon (" + status + ").");
    }

    private static string VerifyWindowIcon(Form form)
    {
        if (form == null || !form.Visible || !form.IsHandleCreated || !form.ShowIcon || !form.ShowInTaskbar)
            throw new InvalidDataException("The main window is not displaying its icon in the taskbar and title bar.");
        foreach (int dpi in new[] { 96, 120, 144, 192 })
        {
            using (Stream data = OpenWindowIcon())
            using (var small = new Icon(data, dpi / 6, dpi / 6))
            {
                if (small.Width != dpi / 6 || small.Height != dpi / 6)
                    throw new InvalidDataException("The small icon has no frame for " + dpi + " DPI.");
                VerifyIconArtwork(small, "Window asset");
            }
            using (Stream data = OpenWindowIcon())
            using (var large = new Icon(data, dpi / 3, dpi / 3))
            {
                if (large.Width != dpi / 3 || large.Height != dpi / 3)
                    throw new InvalidDataException("The large icon has no frame for " + dpi + " DPI.");
                VerifyIconArtwork(large, "Window asset");
            }
            VerifyIconHandle(SendMessageW(form.Handle, WM_GETICON, IntPtr.Zero, new IntPtr(dpi)), "Caption");
            VerifyIconHandle(SendMessageW(form.Handle, WM_GETICON, new IntPtr(1), new IntPtr(dpi)), "Task switcher");
        }
        return "Windows window icon check passed: native window handles; 100%, 125%, 150% and 200% frames.";
    }

    private static void VerifyIconHandle(IntPtr handle, string where)
    {
        if (handle == IntPtr.Zero) throw new InvalidDataException(where + " icon was not assigned.");
        using (Icon icon = Icon.FromHandle(handle)) VerifyIconArtwork(icon, where);
    }

    private static void VerifyIconArtwork(Icon icon, string where)
    {
        // Check the TV's navy background and mint tick, so a generic icon can't pass.
        using (Bitmap pixels = icon.ToBitmap())
        {
            int navy = 0, mint = 0;
            for (int y = 0; y < pixels.Height; y++)
                for (int x = 0; x < pixels.Width; x++)
                {
                    Color c = pixels.GetPixel(x, y);
                    if (c.A > 128 && c.R >= 13 && c.R < 60 && c.G >= 27 && c.G < 85 && c.B >= 50 && c.B < 115) navy++;
                    if (c.A > 128 && c.G > 155 && c.G - c.R > 45 && c.G - c.B > 15) mint++;
                }
            int area = pixels.Width * pixels.Height;
            if (navy < area / 7 || mint < Math.Max(2, area / 120))
                throw new InvalidDataException(where + " is not the Fire TV Tidy icon (" +
                    pixels.Width + "x" + pixels.Height + ", " + navy + " navy pixels, " + mint + " mint pixels).");
        }
    }

    private static void WriteCheckResult(string path, string text)
    {
        using (var file = new FileStream(Path.GetFullPath(path), FileMode.CreateNew, FileAccess.Write, FileShare.None))
        using (var writer = new StreamWriter(file, Utf8))
            writer.WriteLine(text);
    }
}
