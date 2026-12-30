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

[assembly: AssemblyTitle("Dwell Manager")]
[assembly: AssemblyDescription("Fire TV setup, preview and recovery")]
[assembly: AssemblyProduct("Dwell Manager")]
[assembly: AssemblyVersion("2.16.34.0")]
[assembly: AssemblyFileVersion("2.16.34.0")]

internal static class Program
{
    private const string AppTitle = "Dwell Manager";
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
            MessageBox.Show("Open Dwell Manager with no arguments to use the app.", AppTitle,
                MessageBoxButtons.OK, MessageBoxIcon.Information);
            return 2;
        }

        string runtime = null;
        bool ownsRuntime = false, diagnosticWorkStarted = false;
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
                    MessageBox.Show("Dwell Manager is already open in this Windows session.", AppTitle,
                        MessageBoxButtons.OK, MessageBoxIcon.Information);
                    return 3;
                }
            }

            if (registrationCheck || (!check && StartMenuRegistration.IsOwnedInstalledLaunch()))
            {
                stage = "assigning the registered Windows app identity";
                bool identified = StartMenuRegistration.TrySetProcessAppId();
                if (registrationCheck && !identified)
                    throw new IOException("Windows could not set the Dwell app identity.");
            }
            stage = "checking the embedded package checksum";
            byte[] payload = ReadPackagedAssets();
            // Preserve the historic single-instance mutex so old and new apps
            // cannot run together. All active profile/runtime paths use Dwell.
            DwellProfileMigration.Outcome profile = null;
            if (!check)
            {
                stage = "checking or migrating the local Dwell profile";
                profile = DwellProfileMigration.Prepare(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData));
            }
            stage = "preparing an isolated runtime folder";
            string runtimeParent = check ? Path.GetTempPath() : Path.Combine(profile.DataRoot, "Runtime");
            runtimeParent = AssertPlainPath(runtimeParent);
            Directory.CreateDirectory(runtimeParent);
            AssertPlainPath(runtimeParent);
            runtime = Path.Combine(runtimeParent, "Dwell-" + Guid.NewGuid().ToString("N"));
            AssertPlainPath(runtime);
            if (PathExists(runtime)) throw new IOException("The isolated runtime folder already exists.");
            Directory.CreateDirectory(runtime);
            ownsRuntime = true;
            AssertPlainPath(runtime);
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
                diagnosticWorkStarted = true;
                string registration = StartMenuRegistration.CheckInIsolatedFolder(runtime);
                if (output != null) WriteCheckResult(output, registration);
                return 0;
            }

            stage = "starting the Windows PowerShell GUI and checking its window controls";
            // Keep every verified source/payload file open read-only until the
            // GUI exits. Windows FileShare.Read denies writes and deletion.
            // Verification must happen immediately before any script executes.
            string result;
            using (var assets = OpenVerifiedAssets(runtime))
            {
                diagnosticWorkStarted = startupCheck;
                result = RunInterface(runtime, startupCheck, profile);
            }
            stage = "writing the startup-check result";
            if (startupCheck && output != null) WriteCheckResult(output, result);
            return 0;
        }
        catch (Exception ex)
        {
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
            MessageBox.Show(FormatStartupFailure(stage, ex), AppTitle,
                MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
        finally
        {
            if (ownsRuntime) TryRemoveOwnedRuntime(runtime, diagnosticWorkStarted);
            if (ownsSession) session.ReleaseMutex();
            if (session != null) session.Dispose();
        }
    }

    private static string FormatStartupFailure(string stage, Exception error)
    {
        string detail = error.GetBaseException().Message;
        bool powerShellLoadFailure = false;
        for (Exception item = error; item != null; item = item.InnerException)
        {
            var missing = item as FileNotFoundException;
            var failed = item as FileLoadException;
            string name = missing != null ? missing.FileName : (failed != null ? failed.FileName : null);
            if (!String.IsNullOrEmpty(name) &&
                name.IndexOf("System.Management.Automation", StringComparison.OrdinalIgnoreCase) >= 0)
            {
                powerShellLoadFailure = true;
                break;
            }
        }
        string guidance = powerShellLoadFailure
            ? "Windows could not load the PowerShell host. Check Windows PowerShell 5.1 and .NET Framework 4.8."
            : "If you report this problem, include the stage and error shown above.";
        return "Dwell Manager could not open.\r\n\r\nStage: " + stage + "\r\n\r\n" +
            detail + "\r\n\r\n" + guidance;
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

    // The outer ZIP hash detects package corruption. The exact build-time manifest
    // additionally binds each permitted path, length and SHA-256 to the bytes that
    // will be read from disk. This is integrity verification, not a signature.
    private sealed class PayloadEntry
    {
        internal string Name, Digest;
        internal int Length;
    }

    private static string Sha256(Stream input)
    {
        using (var sha = SHA256.Create())
            return BitConverter.ToString(sha.ComputeHash(input)).Replace("-", "").ToLowerInvariant();
    }

    private static bool ValidPayloadName(string name)
    {
        return System.Text.RegularExpressions.Regex.IsMatch(name,
            @"\A(?:App/[A-Za-z0-9-]+\.(?:ps1|json)|App/TidyApps\.apk|Licences/[A-Za-z0-9-]+\.txt)\z");
    }

    private static Dictionary<string, PayloadEntry> ExpectedAssets()
    {
        var expected = new Dictionary<string, PayloadEntry>(StringComparer.Ordinal);
        var folded = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        long total = 0;
        foreach (string line in PayloadIdentity.EntryManifest.Split(';'))
        {
            string[] fields = line.Split('|');
            int length;
            if (fields.Length != 3 || !ValidPayloadName(fields[0]) || !folded.Add(fields[0]) ||
                !Int32.TryParse(fields[1], System.Globalization.NumberStyles.None,
                    System.Globalization.CultureInfo.InvariantCulture, out length) ||
                length < 1 || length > 512 * 1024 || fields[2].Length != 64 ||
                fields[2].Any(c => "0123456789abcdef".IndexOf(c) < 0))
                throw new InvalidDataException("The embedded app manifest is invalid.");
            expected.Add(fields[0], new PayloadEntry { Name = fields[0], Length = length, Digest = fields[2] });
            total += length;
        }
        if (expected.Count != PayloadIdentity.Files || total > 2 * 1024 * 1024)
            throw new InvalidDataException("The embedded app manifest did not pass verification.");
        return expected;
    }

    private static bool PathExists(string path)
    {
        try { File.GetAttributes(path); return true; }
        catch (FileNotFoundException) { return false; }
        catch (DirectoryNotFoundException) { return false; }
    }

    private static string AssertPlainPath(string path)
    {
        if (String.IsNullOrEmpty(path) || !Path.IsPathRooted(path))
            throw new IOException("A local runtime path is required.");
        string full = Path.GetFullPath(path);
        if (Environment.OSVersion.Platform == PlatformID.Win32NT)
        {
            string drive = Path.GetPathRoot(full);
            if (drive.Length != 3 || drive[1] != ':' || full.Substring(drive.Length).Contains(":") ||
                new DriveInfo(drive).DriveType == DriveType.Network)
                throw new IOException("The runtime cannot use network or redirected drive paths.");
        }
        var ancestors = new Stack<string>();
        for (string current = full; !String.IsNullOrEmpty(current); current = Path.GetDirectoryName(current))
            ancestors.Push(current);
        foreach (string ancestor in ancestors)
        {
            if (PathExists(ancestor) && (File.GetAttributes(ancestor) & FileAttributes.ReparsePoint) != 0)
                throw new IOException("The runtime path points to a linked or redirected location.");
        }
        return full;
    }

    private static string AssetPath(string root, string name)
    {
        if (!ValidPayloadName(name)) throw new InvalidDataException("Unexpected app asset path.");
        string fullRoot = AssertPlainPath(root).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
        string path = Path.GetFullPath(Path.Combine(fullRoot, name.Replace('/', Path.DirectorySeparatorChar)));
        if (!path.StartsWith(fullRoot + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("An app asset is outside the isolated runtime.");
        return AssertPlainPath(path);
    }

    private static Dictionary<string, byte[]> ReadVerifiedArchive(byte[] payload, Dictionary<string, PayloadEntry> expected)
    {
        var result = new Dictionary<string, byte[]>(StringComparer.Ordinal);
        if (payload == null || payload.Length < 1 || payload.Length > 2 * 1024 * 1024)
            throw new InvalidDataException("The app archive size did not pass verification.");
        using (var stream = new MemoryStream(payload, false))
        using (var assets = new ZipArchive(stream, ZipArchiveMode.Read))
        {
            if (assets.Entries.Count != expected.Count)
                throw new InvalidDataException("The app file count did not pass verification.");
            foreach (ZipArchiveEntry file in assets.Entries)
            {
                PayloadEntry entry;
                if (!expected.TryGetValue(file.FullName, out entry) || result.ContainsKey(file.FullName) ||
                    file.Length != entry.Length)
                    throw new InvalidDataException("An embedded app file did not match the manifest.");
                byte[] data = new byte[entry.Length];
                using (Stream input = file.Open())
                {
                    int done = 0;
                    while (done < data.Length)
                    {
                        int count = input.Read(data, done, data.Length - done);
                        if (count == 0) throw new InvalidDataException("An embedded app file could not be read completely.");
                        done += count;
                    }
                    if (input.ReadByte() != -1) throw new InvalidDataException("An embedded app file exceeds its manifest size.");
                }
                using (var content = new MemoryStream(data, false))
                    if (Sha256(content) != entry.Digest)
                        throw new InvalidDataException("An embedded app file did not match its manifest checksum.");
                result.Add(entry.Name, data);
            }
        }
        if (result.Count != expected.Count) throw new InvalidDataException("An embedded app file is missing.");
        return result;
    }

    private static void ExtractAssets(byte[] payload, string root)
    {
        var expected = ExpectedAssets();
        // Validate ALL names and contents first. Invalid archives write nothing.
        var content = ReadVerifiedArchive(payload, expected);
        root = AssertPlainPath(root);
        if (!Directory.Exists(root) || Directory.GetFileSystemEntries(root).Length != 0)
            throw new IOException("The isolated runtime must be an empty, plain folder.");
        foreach (var item in content)
        {
            string path = AssetPath(root, item.Key);
            string folder = Path.GetDirectoryName(path);
            Directory.CreateDirectory(folder);
            AssertPlainPath(folder);
            path = AssetPath(root, item.Key);
            using (var target = new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            {
                target.Write(item.Value, 0, item.Value.Length);
                target.Flush(true);
            }
        }
        VerifyExtractedAssets(root);
    }

    private sealed class AssetReadLease : IDisposable
    {
        internal readonly List<FileStream> Files = new List<FileStream>();
        public void Dispose()
        {
            foreach (var file in Files) file.Dispose();
            Files.Clear();
        }
    }

    private static AssetReadLease OpenVerifiedAssets(string root)
    {
        root = AssertPlainPath(root);
        var expected = ExpectedAssets();
        var seen = new HashSet<string>(StringComparer.Ordinal);
        var folders = new HashSet<string>(expected.Keys.Select(name => name.Split('/')[0]), StringComparer.Ordinal);
        var lease = new AssetReadLease();
        try
        {
            foreach (string directory in Directory.GetFileSystemEntries(root))
            {
                AssertPlainPath(directory);
                string folder = Path.GetFileName(directory);
                if (!folders.Remove(folder) || !Directory.Exists(directory))
                    throw new InvalidDataException("The runtime contains an unexpected file or folder.");
                foreach (string file in Directory.GetFileSystemEntries(directory))
                {
                    string name = folder + "/" + Path.GetFileName(file);
                    PayloadEntry entry;
                    if (!expected.TryGetValue(name, out entry) || !seen.Add(name) || !File.Exists(file))
                        throw new InvalidDataException("The runtime contains an unexpected app file.");
                    string checkedPath = AssetPath(root, name);
                    var input = new FileStream(checkedPath, FileMode.Open, FileAccess.Read, FileShare.Read);
                    lease.Files.Add(input);
                    if (input.Length != entry.Length || Sha256(input) != entry.Digest)
                        throw new InvalidDataException("An extracted app file did not match its manifest checksum.");
                }
            }
            if (seen.Count != expected.Count || folders.Count != 0)
                throw new InvalidDataException("An extracted app file is missing.");
            return lease;
        }
        catch { lease.Dispose(); throw; }
    }

    private static void VerifyExtractedAssets(string root)
    {
        using (var assets = OpenVerifiedAssets(root)) { }
    }

    private static void AssertPlainTree(string path)
    {
        AssertPlainPath(path);
        if (Directory.Exists(path))
            foreach (string entry in Directory.GetFileSystemEntries(path)) AssertPlainTree(entry);
    }

    private static void TryRemoveOwnedRuntime(string root, bool diagnosticWorkStarted)
    {
        // Only delete known matching payload files in the app's newly created
        // folder. If altered or unexpected content appeared, leave it alone.
        // Diagnostic-only subtrees are generated by the isolated QA modes.
        try
        {
            root = AssertPlainPath(root);
            if (!Directory.Exists(root)) return;
            if (diagnosticWorkStarted)
            {
                foreach (string name in new [] { "TestProfile", "Start test [isolated]" })
                {
                    string folder = Path.Combine(root, name);
                    if (!Directory.Exists(folder)) continue;
                    AssertPlainTree(folder);
                    Directory.Delete(folder, true);
                }
            }
            foreach (PayloadEntry entry in ExpectedAssets().Values)
            {
                string file = AssetPath(root, entry.Name);
                if (!File.Exists(file)) continue;
                bool match;
                using (var input = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.Read))
                    match = input.Length == entry.Length && Sha256(input) == entry.Digest;
                if (match) File.Delete(AssertPlainPath(file));
            }
            foreach (string name in new [] { "App", "Licences" })
            {
                string folder = AssertPlainPath(Path.Combine(root, name));
                if (Directory.Exists(folder) && Directory.GetFileSystemEntries(folder).Length == 0)
                    Directory.Delete(folder, false);
            }
            if (Directory.GetFileSystemEntries(root).Length == 0)
                Directory.Delete(AssertPlainPath(root), false);
        }
        catch (InvalidDataException) { }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }

    [MethodImpl(MethodImplOptions.NoInlining)]
    private static string RunInterface(string root, bool check, DwellProfileMigration.Outcome profile)
    {
        InitialSessionState state = InitialSessionState.CreateDefault();
        // Use the installed Windows host and leave execution policy unchanged.
        using (Stream iconData = OpenWindowIcon())
        using (var icon = new Icon(iconData, SystemInformation.IconSize))
        using (Stream brandData = OpenBrandImage())
        using (var brand = new Bitmap(brandData))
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
            shell.AddParameter("ManagerBrandImage", brand);
            if (!check)
            {
                shell.AddParameter("ManageStartMenu", new Func<string, string>(StartMenuRegistration.ForCurrentUser));
                shell.AddParameter("ProfileDataRoot", profile.DataRoot);
                shell.AddParameter("ProfileMigrationStatus", profile.Status);
                string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
                shell.AddParameter("ResolveProfileAdbPath", new Func<string, string>(path => DwellProfileMigration.ResolveMigratedAdbPath(local, path)));
            }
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
        if (stream == null) throw new InvalidDataException("The Dwell Manager window icon is missing.");
        return stream;
    }

    private static Stream OpenBrandImage()
    {
        Stream stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("DwellManager.Brand.png");
        if (stream == null) throw new InvalidDataException("The Manager header image is missing.");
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
        DwellMainForm main = form as DwellMainForm;
        if (main == null || !main.Visible || !main.IsHandleCreated || !main.ShowIcon || !main.ShowInTaskbar)
            throw new InvalidDataException("The actual main window is not displaying the taskbar and caption icon.");
        main.VerifyNativeRoot();
        VerifyWindowIconFrames(main);
        // Exercise real HWND destruction/recreation and stable icon ownership,
        // inside the same Application.Run loop that a normal launch uses.
        main.RecreateForIconCheck();
        Application.DoEvents();
        main.VerifyNativeRoot();
        VerifyWindowIconFrames(main);
        return "Windows main window icon check passed: actual host HWND, unowned taskbar main form, SMALL/BIG/SMALL2 icons before and after handle recreation. " + main.NativeWindowIconStatus();
    }

    private static void VerifyWindowIconFrames(Form form)
    {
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
            VerifyIconHandle(SendMessageW(form.Handle, WM_GETICON, new IntPtr(2), new IntPtr(dpi)), "Taskbar small icon");
        }
    }

    private static void VerifyIconHandle(IntPtr handle, string where)
    {
        if (handle == IntPtr.Zero) throw new InvalidDataException(where + " icon was not assigned.");
        using (Icon icon = Icon.FromHandle(handle)) VerifyIconArtwork(icon, where);
    }

    private static bool IsDwellNavy(Color c)
    {
        return c.A > 128 && c.R >= 8 && c.R <= 42 && c.G >= 18 && c.G <= 58 &&
            c.B >= 32 && c.B <= 90 && c.B - c.G >= 10;
    }

    private static bool IsDwellBlue(Color c)
    {
        return c.A > 128 && c.R >= 30 && c.R <= 155 && c.G >= 85 && c.G <= 205 &&
            c.B >= 160 && c.B - c.G >= 28;
    }

    private static bool IsDwellPale(Color c)
    {
        return c.A > 128 && c.R >= 155 && c.G >= 180 && c.B >= 210 && c.B - c.R >= 10;
    }

    private static bool DwellPixelNear(Color actual, Color expected)
    {
        return actual.A > 128 && Math.Abs(actual.R - expected.R) <= 42 &&
            Math.Abs(actual.G - expected.G) <= 42 && Math.Abs(actual.B - expected.B) <= 42;
    }

    private static void VerifyIconArtwork(Icon icon, string where)
    {
        // Recognize the navy tile, glacier-blue handset and pale remote face.
        // Compare the opaque core and the artwork (not only background) against
        // the same-size managed reference. Allow Windows shell compositing and
        // edge antialias rounding without passing unrelated navy icons.
        using (Bitmap pixels = icon.ToBitmap())
        using (Stream data = OpenWindowIcon())
        using (Icon referenceIcon = new Icon(data, pixels.Width, pixels.Height))
        using (Bitmap reference = referenceIcon.ToBitmap())
        {
            if (pixels.Width != reference.Width || pixels.Height != reference.Height)
                throw new InvalidDataException(where + " icon dimensions do not match the managed artwork.");
            int navy = 0, blue = 0, pale = 0, core = 0, matched = 0, art = 0, matchedArt = 0;
            for (int y = 0; y < pixels.Height; y++)
                for (int x = 0; x < pixels.Width; x++)
                {
                    Color c = pixels.GetPixel(x, y), expected = reference.GetPixel(x, y);
                    if (IsDwellNavy(c)) navy++;
                    if (IsDwellBlue(c)) blue++;
                    if (IsDwellPale(c)) pale++;
                    if (expected.A < 220) continue;
                    core++;
                    bool near = DwellPixelNear(c, expected);
                    if (near) matched++;
                    if (!IsDwellBlue(expected) && !IsDwellPale(expected)) continue;
                    art++;
                    if (near) matchedArt++;
                }
            int area = pixels.Width * pixels.Height;
            if (navy < area / 7 || blue < Math.Max(3, area / 13) || pale < Math.Max(2, area / 100) ||
                core < area / 2 || art < Math.Max(5, area / 15) ||
                matched * 100 < core * 80 || matchedArt * 100 < art * 65)
                throw new InvalidDataException(where + " does not match the Dwell Manager blue remote icon (" +
                    pixels.Width + "x" + pixels.Height + ", " + navy + " navy, " + blue + " blue, " + pale +
                    " pale pixels; core " + matched + "/" + core + ", artwork " + matchedArt + "/" + art + ").");
        }
    }

    private static void WriteCheckResult(string path, string text)
    {
        using (var file = new FileStream(Path.GetFullPath(path), FileMode.CreateNew, FileAccess.Write, FileShare.None))
        using (var writer = new StreamWriter(file, Utf8))
            writer.WriteLine(text);
    }
}
