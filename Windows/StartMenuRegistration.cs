using System;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using System.Security.Cryptography;
using System.Text;

internal sealed class StartMenuRegistration
{
    internal const string AppId = "Dwell.Manager.Windows";
    private const string LegacyAppId = "FireTVTidy.Desktop";
    // Icon path is an explicit artwork revision; do not overwrite another file.
    private const string PreviousIconName = "Dwell-Manager-Remote-0c705f91.ico";
    private const string IconName = "Dwell-Manager-Remote-aa77a092.ico";
    private const string IconHash = "aa77a09244df3f5b49c5cbf9ca3b669d61ad24bc4ca04bbb50abbafb0af5c9c7";
    private string InstalledIcon { get { return Path.Combine(AppFolder, IconName); } }
    private const string ShortcutName = "Dwell Manager.lnk";
    private const string OwnershipHeader = "Dwell.StartMenu.v1";
    private readonly string source, profile, programs;
    private string AppFolder { get { return Path.Combine(profile, "Installed"); } }
    private string InstalledExe { get { return Path.Combine(AppFolder, "Dwell-Manager.exe"); } }
    private string Shortcut { get { return Path.Combine(programs, ShortcutName); } }
    private string Ownership { get { return Path.Combine(profile, "start-menu-owner"); } }

    private StartMenuRegistration(string sourcePath, string profileFolder, string programsFolder)
    {
        source = LocalPath(sourcePath);
        profile = LocalPath(profileFolder);
        programs = LocalPath(programsFolder);
    }

    internal static string ForCurrentUser(string action)
    {
        string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData,
            Environment.SpecialFolderOption.DoNotVerify);
        string programs = Environment.GetFolderPath(Environment.SpecialFolder.Programs,
            Environment.SpecialFolderOption.DoNotVerify);
        if (String.IsNullOrEmpty(local) || String.IsNullOrEmpty(programs))
            throw new IOException("Windows did not provide the current user's Start menu or local app folder.");
        var manager = new StartMenuRegistration(Assembly.GetExecutingAssembly().Location,
            Path.Combine(local, "Dwell"), programs);
        switch (action)
        {
            case "Describe": return manager.Describe();
            case "Add":
                string added = manager.Add();
                SHChangeNotify(0x00002000, 5, manager.InstalledExe, IntPtr.Zero); // SHCNE_UPDATEITEM
                SHChangeNotify(0x00002000, 5, manager.Shortcut, IntPtr.Zero);
                SHChangeNotify(0x00001000, 5, manager.programs, IntPtr.Zero); // SHCNE_UPDATEDIR
                return added;
            case "Remove":
                string removed = manager.Remove();
                SHChangeNotify(4, 5, manager.Shortcut, IntPtr.Zero); // SHCNE_DELETE, SHCNF_PATHW
                return removed;
            default: throw new ArgumentException("Unknown Start menu action.");
        }
    }

    private string Describe()
    {
        AssertPlainPath(profile);
        AssertPlainPath(Shortcut);
        string state = File.Exists(Shortcut)
            ? (IsOurShortcut(Shortcut) ? "Your Dwell Manager Start entry is present." :
                "A different shortcut already uses the name Dwell Manager. It will not be changed.")
            : "Dwell Manager has no Start shortcut in this Windows account.";
        return state + Environment.NewLine + Environment.NewLine + "App copy: " + InstalledExe +
            Environment.NewLine + "Start shortcut: " + Shortcut;
    }

    private string Add()
    {
        AssertPlainPath(source);
        AssertPlainPath(InstalledExe);
        AssertPlainPath(Ownership);
        AssertPlainPath(Shortcut);
        if (Directory.Exists(Shortcut) || Directory.Exists(InstalledExe) || Directory.Exists(Ownership))
            throw new IOException("A folder already uses a Dwell Manager Start setup file name. No files were changed.");
        bool linkExists = File.Exists(Shortcut);
        string existingLinkHash = linkExists ? Hash(Shortcut) : null;
        if (linkExists && !IsOurShortcut(Shortcut))
            throw new IOException("A different Dwell Manager shortcut already exists. No files were changed.");
        string sourceHash = Hash(source);
        bool installedExists = File.Exists(InstalledExe);
        string oldHash = installedExists ? Hash(InstalledExe) : null;
        string[] owners = ReadOwnership();
        if (installedExists && !owners.Contains(oldHash, StringComparer.Ordinal))
            throw new IOException("A file already uses the installed app location and does not match this app's record. No files were changed.");
        if (installedExists && oldHash != sourceHash && GetVersion(source).CompareTo(GetVersion(InstalledExe)) < 0)
            throw new IOException("A newer Dwell Manager copy is already installed. Start still opens the newer version.");

        AssertPlainPath(InstalledIcon);
        if (Directory.Exists(InstalledIcon) || (File.Exists(InstalledIcon) && Hash(InstalledIcon) != IconHash))
            throw new IOException("A different file uses the shortcut icon name. Nothing was replaced.");
        Directory.CreateDirectory(AppFolder);
        Directory.CreateDirectory(programs);
        EnsureInstalledIcon();
        if (sourceHash != oldHash)
        {
            string stage = Path.Combine(AppFolder, ".copy-" + Guid.NewGuid().ToString("N"));
            try
            {
                // Normal Windows copy preserves the executable and its stream metadata. Don't unblock it.
                File.Copy(source, stage, false);
                if (Hash(stage) != sourceHash) throw new IOException("The source changed while it was being copied.");
                // If interrupted, both the previously owned hash and the incoming hash remain recognizable.
                SaveOwnership(sourceHash, oldHash);
                AssertPlainPath(InstalledExe);
                if (installedExists)
                {
                    if (Hash(InstalledExe) != oldHash) throw new IOException("The installed file changed during setup.");
                    File.Replace(stage, InstalledExe, null);
                }
                else File.Move(stage, InstalledExe);
            }
            finally { if (File.Exists(stage)) File.Delete(stage); }
        }
        if (!linkExists || !IsCurrentShortcut(Shortcut))
        {
            string staging = Path.Combine(profile, ".start-link-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(staging);
            string stagedLink = Path.Combine(staging, ShortcutName);
            try
            {
                WriteShortcut(stagedLink, InstalledExe, AppId, InstalledIcon);
                if (!IsOurShortcut(stagedLink)) throw new IOException("The Windows shortcut could not be verified.");
                if (!linkExists) File.Move(stagedLink, Shortcut); // Never overwrite a new unrelated entry.
                else {
                    AssertPlainPath(Shortcut);
                    if (!IsOurShortcut(Shortcut) || Hash(Shortcut) != existingLinkHash)
                        throw new IOException("The Start shortcut changed during setup and was left alone.");
                    File.Replace(stagedLink, Shortcut, null); // Explicit Add; replace only a recognized legacy link.
                }
            }
            finally
            {
                if (File.Exists(stagedLink)) File.Delete(stagedLink);
                Directory.Delete(staging);
            }
        }
        if (!IsCurrentShortcut(Shortcut)) throw new IOException("The Start shortcut changed during setup.");
        return "Start entry ready. Search Windows Start for Dwell Manager.";
    }

    private void EnsureInstalledIcon()
    {
        if (File.Exists(InstalledIcon)) { if (Hash(InstalledIcon) == IconHash) return; throw new IOException("The shortcut icon changed."); }
        string stage = Path.Combine(AppFolder, ".icon-" + Guid.NewGuid().ToString("N"));
        try {
            using (var bytes = Assembly.GetExecutingAssembly().GetManifestResourceStream("FireTVTidy.Window.ico"))
            using (var output = new FileStream(stage, FileMode.CreateNew, FileAccess.Write, FileShare.None)) {
                if (bytes == null) throw new InvalidDataException("The Manager icon is missing.");
                bytes.CopyTo(output);
            }
            if (Hash(stage) != IconHash) throw new InvalidDataException("The Manager icon did not match.");
            AssertPlainPath(InstalledIcon);
            File.Move(stage, InstalledIcon);
        } finally { if (File.Exists(stage)) File.Delete(stage); }
    }

    private bool IsCurrentShortcut(string path) { return MatchesShortcut(path, false); }
    private string Remove()
    {
        AssertPlainPath(Shortcut);
        if (Directory.Exists(Shortcut)) throw new IOException("An unrelated folder uses the shortcut name and was left alone.");
        if (!File.Exists(Shortcut)) return "There is no Dwell Manager Start shortcut to remove.";
        if (!IsOurShortcut(Shortcut))
            throw new IOException("This shortcut was not created by Dwell Manager and was left alone.");
        File.Delete(Shortcut);
        return "Start shortcut removed. The app copy, portable download, settings and Undo records were kept.";
    }

    private bool IsOurShortcut(string path) { return MatchesShortcut(path, true); }
    private bool MatchesShortcut(string path, bool acceptLegacy)
    {
        try
        {
            return MatchIconRoute(ReadShortcut(path), InstalledExe, InstalledIcon, AppFolder, acceptLegacy);
        }
        catch (COMException) { return false; }
        catch (IOException) { return false; }
    }

    // Pure routing predicate shared by the Windows Shell path and regression tests.
    private static bool MatchIconRoute(ShortcutInfo details, string exe, string icon, string folder, bool acceptLegacy)
    {
        if (details == null) return false;
        return String.Equals(details.Target, exe, StringComparison.OrdinalIgnoreCase) &&
            String.Equals(details.Folder, folder, StringComparison.OrdinalIgnoreCase) &&
            details.IconIndex == 0 && details.Arguments == "" &&
            ((details.AppId == AppId && String.Equals(details.Icon, icon, StringComparison.OrdinalIgnoreCase)) ||
             (acceptLegacy && ((details.AppId == LegacyAppId && String.Equals(details.Icon, exe, StringComparison.OrdinalIgnoreCase)) ||
              (details.AppId == AppId && String.Equals(details.Icon, folder.TrimEnd('\\', '/') + "\\" + PreviousIconName, StringComparison.OrdinalIgnoreCase)))));
    }

    private string[] ReadOwnership()
    {
        if (!File.Exists(Ownership)) return new string[0];
        if (new FileInfo(Ownership).Length > 180) throw new IOException("The Start menu ownership record is invalid.");
        string[] lines = File.ReadAllLines(Ownership, Encoding.UTF8);
        if (lines.Length < 2 || lines.Length > 3 || lines[0] != OwnershipHeader ||
            lines.Skip(1).Any(line => line.Length != 64 || line.Any(c => !"0123456789abcdef".Contains(c))))
            throw new IOException("The Start menu ownership record is invalid. Existing files were left alone.");
        return lines.Skip(1).ToArray();
    }

    private void SaveOwnership(string sourceHash, string oldHash)
    {
        string temp = Path.Combine(profile, ".start-menu-" + Guid.NewGuid().ToString("N"));
        try
        {
            using (var output = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            using (var writer = new StreamWriter(output, new UTF8Encoding(false)))
            {
                writer.WriteLine(OwnershipHeader);
                writer.WriteLine(sourceHash);
                if (oldHash != null && oldHash != sourceHash) writer.WriteLine(oldHash);
            }
            AssertPlainPath(Ownership);
            if (File.Exists(Ownership)) File.Replace(temp, Ownership, null);
            else File.Move(temp, Ownership);
        }
        finally { if (File.Exists(temp)) File.Delete(temp); }
    }

    private static Version GetVersion(string path)
    {
        Version number = AssemblyName.GetAssemblyName(path).Version;
        if (number == null) throw new InvalidDataException("The Windows app had no assembly version.");
        return number;
    }

    private static string LocalPath(string path)
    {
        if (String.IsNullOrEmpty(path) || !Path.IsPathRooted(path))
            throw new IOException("Start registration needs a local Windows path.");
        string full = Path.GetFullPath(path);
        string drive = Path.GetPathRoot(full);
        if (drive.Length != 3 || drive[1] != ':' || full.Substring(drive.Length).Contains(":") ||
            new DriveInfo(drive).DriveType == DriveType.Network)
            throw new IOException("Start registration does not use network or redirected drive paths.");
        return full;
    }

    private static void AssertPlainPath(string path)
    {
        var ancestors = new System.Collections.Generic.Stack<string>();
        for (string current = path; !String.IsNullOrEmpty(current); current = Path.GetDirectoryName(current))
            ancestors.Push(current);
        foreach (string current in ancestors)
        {
            try
            {
                if ((File.GetAttributes(current) & FileAttributes.ReparsePoint) != 0)
                    throw new IOException("Start registration cannot use a linked or redirected folder or file.");
            }
            catch (FileNotFoundException) { }
            catch (DirectoryNotFoundException) { }
        }
    }

    private static string Hash(string path)
    {
        using (var input = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read))
        using (var sha = SHA256.Create())
            return BitConverter.ToString(sha.ComputeHash(input)).Replace("-", "").ToLowerInvariant();
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern void SHChangeNotify(int eventId, uint flags, string path, IntPtr unused);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int SetCurrentProcessExplicitAppUserModelID(string id);
    [DllImport("shell32.dll", ExactSpelling = true)]
    private static extern int GetCurrentProcessExplicitAppUserModelID(out IntPtr id);
    [DllImport("ole32.dll", ExactSpelling = true)]
    private static extern int PropVariantClear(ref PropVariant value);

    // The Windows app identity must have a real, owned, installed Start link. A
    // portable download has no such relationship, and uses Windows's own shell identity.
    internal static bool IsOwnedInstalledLaunch()
    {
        try {
            string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData, Environment.SpecialFolderOption.DoNotVerify);
            string programs = Environment.GetFolderPath(Environment.SpecialFolder.Programs, Environment.SpecialFolderOption.DoNotVerify);
            if (String.IsNullOrEmpty(local) || String.IsNullOrEmpty(programs)) return false;
            var manager = new StartMenuRegistration(Assembly.GetExecutingAssembly().Location, Path.Combine(local, "Dwell"), programs);
            if (!String.Equals(manager.source, manager.InstalledExe, StringComparison.OrdinalIgnoreCase)) return false;
            manager.AssertInstalledRoutes();
            return File.Exists(manager.InstalledIcon) && Hash(manager.InstalledIcon) == IconHash &&
                manager.ReadOwnership().Contains(Hash(manager.source), StringComparer.Ordinal) &&
                File.Exists(manager.Shortcut) && manager.IsCurrentShortcut(manager.Shortcut);
        } catch (IOException) { return false; } catch (UnauthorizedAccessException) { return false; }
          catch (COMException) { return false; }
    }

    private void AssertInstalledRoutes()
    {
        AssertPlainPath(source);
        AssertPlainPath(InstalledIcon);
        AssertPlainPath(Ownership);
        AssertPlainPath(Shortcut);
    }

    internal static bool TrySetProcessAppId()
    {
        return SetCurrentProcessExplicitAppUserModelID(AppId) >= 0;
    }

    private static string ReadProcessAppId()
    {
        IntPtr value;
        Marshal.ThrowExceptionForHR(GetCurrentProcessExplicitAppUserModelID(out value));
        try { return Marshal.PtrToStringUni(value); }
        finally { Marshal.FreeCoTaskMem(value); }
    }

    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    private struct PropertyKey
    {
        public Guid Format;
        public uint Id;
    }

    // PROPVARIANT's union starts at byte 8 and its full size on this x64 target is 24 bytes.
    [StructLayout(LayoutKind.Explicit, Size = 24)]
    private struct PropVariant
    {
        [FieldOffset(0)] public ushort Type;
        [FieldOffset(8)] public IntPtr Text;
    }

    [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IPropertyStore
    {
        void GetCount(out uint count);
        void GetAt(uint index, out PropertyKey key);
        void GetValue(ref PropertyKey key, out PropVariant value);
        void SetValue(ref PropertyKey key, ref PropVariant value);
        void Commit();
    }

    [ComImport, Guid("000214F9-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IShellLinkW
    {
        void GetPath([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder path, int size, IntPtr data, uint flags);
        void GetIDList(out IntPtr id);
        void SetIDList(IntPtr id);
        void GetDescription([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder text, int size);
        void SetDescription([MarshalAs(UnmanagedType.LPWStr)] string text);
        void GetWorkingDirectory([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder path, int size);
        void SetWorkingDirectory([MarshalAs(UnmanagedType.LPWStr)] string path);
        void GetArguments([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder text, int size);
        void SetArguments([MarshalAs(UnmanagedType.LPWStr)] string text);
        void GetHotkey(out short hotkey);
        void SetHotkey(short hotkey);
        void GetShowCmd(out int show);
        void SetShowCmd(int show);
        void GetIconLocation([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder path, int size, out int index);
        void SetIconLocation([MarshalAs(UnmanagedType.LPWStr)] string path, int index);
        void SetRelativePath([MarshalAs(UnmanagedType.LPWStr)] string path, uint reserved);
        void Resolve(IntPtr owner, uint flags);
        void SetPath([MarshalAs(UnmanagedType.LPWStr)] string path);
    }

    private static PropertyKey AppIdProperty()
    {
        return new PropertyKey { Format = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"), Id = 5 };
    }

    private static object CreateShellLink()
    {
        return Activator.CreateInstance(Type.GetTypeFromCLSID(
            new Guid("00021401-0000-0000-C000-000000000046"), true));
    }

    private static void WriteShortcut(string path, string target, string id, string iconPath)
    {
        object instance = CreateShellLink();
        try
        {
            var link = (IShellLinkW)instance;
            link.SetPath(target);
            link.SetWorkingDirectory(Path.GetDirectoryName(target));
            link.SetArguments("");
            link.SetDescription("Dwell Manager");
            link.SetIconLocation(iconPath, 0);
            var property = AppIdProperty();
            var store = (IPropertyStore)instance;
            var value = new PropVariant { Type = 31, Text = Marshal.StringToCoTaskMemUni(id) };
            try { store.SetValue(ref property, ref value); store.Commit(); }
            finally { PropVariantClear(ref value); }
            ((IPersistFile)instance).Save(path, true);
        }
        finally { Marshal.FinalReleaseComObject(instance); }
    }

    private sealed class ShortcutInfo
    {
        internal string Target, Icon, Folder, AppId, Arguments;
        internal int IconIndex;
    }

    private static ShortcutInfo ReadShortcut(string path)
    {
        object instance = CreateShellLink();
        try
        {
            ((IPersistFile)instance).Load(path, 0);
            var link = (IShellLinkW)instance;
            var target = new StringBuilder(32768);
            var icon = new StringBuilder(32768);
            var folder = new StringBuilder(32768);
            var arguments = new StringBuilder(32768);
            int index;
            link.GetPath(target, target.Capacity, IntPtr.Zero, 4); // SLGP_RAWPATH, not interactive resolution.
            link.GetIconLocation(icon, icon.Capacity, out index);
            link.GetWorkingDirectory(folder, folder.Capacity);
            link.GetArguments(arguments, arguments.Capacity);
            var property = AppIdProperty();
            PropVariant value;
            ((IPropertyStore)instance).GetValue(ref property, out value);
            try
            {
                return new ShortcutInfo { Target = target.ToString(), Icon = icon.ToString(), Folder = folder.ToString(),
                    Arguments = arguments.ToString(), IconIndex = index,
                    AppId = value.Type == 31 ? Marshal.PtrToStringUni(value.Text) : "" };
            }
            finally { PropVariantClear(ref value); }
        }
        finally { Marshal.FinalReleaseComObject(instance); }
    }

    private static void Require(bool ok, string message)
    {
        if (!ok) throw new InvalidDataException("Start menu check: " + message);
    }

    private static void ExpectConflict(Action attempt, string expected)
    {
        try { attempt(); }
        catch (IOException error) when (error.Message.IndexOf(expected, StringComparison.Ordinal) >= 0) { return; }
        throw new InvalidDataException("Start menu check: a conflicting path was not refused.");
    }

    internal static string CheckInIsolatedFolder(string root)
    {
        string fakeRoot = Path.Combine(root, "Start test [isolated]");
        string local = Path.Combine(fakeRoot, "Local profile");
        string programs = Path.Combine(fakeRoot, "Test Programs");
        string source = Path.Combine(fakeRoot, "Downloads copy.exe");
        Directory.CreateDirectory(local);
        File.Copy(Assembly.GetExecutingAssembly().Location, source, false);
        var check = new StartMenuRegistration(source, local, programs);
        string prefs = Path.Combine(local, "automatic-setup.json");
        string undo = Path.Combine(local, "Backups");
        Directory.CreateDirectory(undo);
        string record = Path.Combine(undo, "undo-record.json");
        File.WriteAllText(prefs, "keep DNS and profiles");
        File.WriteAllText(record, "keep Undo");
        string before = Hash(source);
        check.Describe();
        Require(!Directory.Exists(programs) && !Directory.Exists(check.AppFolder), "looking up status registered something.");

        Directory.CreateDirectory(programs);
        Directory.CreateDirectory(check.Shortcut);
        ExpectConflict(() => check.Add(), "folder already uses");
        ExpectConflict(() => check.Remove(), "unrelated folder");
        Require(Directory.Exists(check.Shortcut) && !Directory.Exists(check.AppFolder),
            "a conflicting directory was not left unchanged.");
        Directory.Delete(check.Shortcut);
        WriteShortcut(check.Shortcut, source, "Different.FireTVShortcut", source);
        string foreign = Hash(check.Shortcut);
        ExpectConflict(() => check.Add(), "different");
        ExpectConflict(() => check.Remove(), "not created");
        Require(Hash(check.Shortcut) == foreign && !Directory.Exists(check.AppFolder), "an unrelated shortcut or app file changed.");
        File.Delete(check.Shortcut);

        Directory.CreateDirectory(check.AppFolder);
        File.WriteAllText(check.InstalledExe, "not a Dwell Manager executable");
        string foreignExe = Hash(check.InstalledExe);
        ExpectConflict(() => check.Add(), "does not match");
        Require(Hash(check.InstalledExe) == foreignExe && !File.Exists(check.Shortcut), "an unrelated executable was overwritten.");
        File.Delete(check.InstalledExe);

        check.Add();
        Require(check.IsOurShortcut(check.Shortcut) && Hash(check.InstalledExe) == before &&
            ReadProcessAppId() == AppId, "Start shortcut, icon, target or AppUserModelID did not match.");
        Require(Hash(check.InstalledIcon) == IconHash && check.IsCurrentShortcut(check.Shortcut), "the new Start icon did not match.");
        File.Delete(check.Shortcut);
        WriteShortcut(check.Shortcut, check.InstalledExe, LegacyAppId, check.InstalledExe);
        Require(check.IsOurShortcut(check.Shortcut) && !check.IsCurrentShortcut(check.Shortcut), "legacy shortcut recognition failed.");
        check.Add();
        Require(check.IsCurrentShortcut(check.Shortcut), "a verified legacy shortcut did not migrate.");
        File.Delete(check.Shortcut);
        WriteShortcut(check.Shortcut, check.InstalledExe, AppId, Path.Combine(check.AppFolder, PreviousIconName));
        Require(check.IsOurShortcut(check.Shortcut) && !check.IsCurrentShortcut(check.Shortcut), "2.16.32 shortcut was not recognized.");
        check.Add();
        Require(check.IsCurrentShortcut(check.Shortcut), "2.16.32 shortcut did not migrate.");
        string stableLink = Hash(check.Shortcut);
        check.Add();
        Require(Hash(check.Shortcut) == stableLink && Hash(source) == before, "adding again changed an existing entry.");
        File.AppendAllText(source, "test the update of an owned copy");
        check.Add();
        Require(Hash(check.InstalledExe) == Hash(source) && Hash(check.Shortcut) == stableLink &&
            Directory.GetFiles(check.AppFolder).Length == 2,
            "updating the owned copy changed the shortcut or left extra files.");
        check.Remove();
        check.Remove();
        Require(!File.Exists(check.Shortcut) && File.Exists(check.InstalledExe) &&
            File.ReadAllText(prefs) == "keep DNS and profiles" && File.ReadAllText(record) == "keep Undo",
            "removing the shortcut affected the app, settings or Undo.");
        check.Add();
        Require(check.IsOurShortcut(check.Shortcut), "could not re-add the same Start entry.");
        return "Windows Start check passed: stable target and icon, AppUserModelID, no automatic registration, conflicts unchanged, update and removal preserve the profile.";
    }
}
