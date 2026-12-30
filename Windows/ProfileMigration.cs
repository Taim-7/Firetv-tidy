using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;

// Windows profile migration, only invoked after the shared legacy session mutex.
// No ADB, registry, shortcut, or TV operations. Original data is never removed.
public static class DwellProfileMigration
{
    private const string LegacyName = "FireTV-Tidy";
    private const string CurrentName = "Dwell";
    private const string MarkerName = ".dwell-profile-v1";
    private const string MarkerHeader = "Dwell.Profile.v1";

    public sealed class Outcome
    {
        public readonly string DataRoot, Status;
        public readonly int Files;
        public readonly long Bytes;
        public readonly bool LegacyRetained, LegacyChanged;
        internal Outcome(string root, string status, int files, long bytes, bool retained, bool changed)
        { DataRoot = root; Status = status; Files = files; Bytes = bytes; LegacyRetained = retained; LegacyChanged = changed; }
    }

    private sealed class Entry
    {
        internal string Name, Digest;
        internal long Bytes, Ticks;
        internal bool Directory;
    }

    private sealed class Snapshot
    {
        internal readonly List<Entry> Entries = new List<Entry>();
        internal int Files { get { return Entries.Count(e => !e.Directory); } }
        internal long Bytes { get { return Entries.Where(e => !e.Directory).Aggregate(0L, (sum, e) => checked(sum + e.Bytes)); } }
        internal string Fingerprint(bool content, bool watchLog)
        {
            // Length-prefix records; unambiguous even when paths contain whitespace.
            using (var hash = SHA256.Create())
            using (var sink = new CryptoStream(Stream.Null, hash, CryptoStreamMode.Write))
            using (var writer = new BinaryWriter(sink, new UTF8Encoding(false), true))
            {
                foreach (Entry e in Entries.OrderBy(e => e.Name, StringComparer.OrdinalIgnoreCase))
                {
                    if (!watchLog && !e.Directory && String.Equals(e.Name, "startup.log", StringComparison.OrdinalIgnoreCase))
                        continue; // Starting an old exe alone rewrites this log.
                    writer.Write(e.Name);
                    writer.Write(e.Directory);
                    if (!e.Directory) { writer.Write(e.Bytes); if (content) writer.Write(e.Digest); else writer.Write(e.Ticks); }
                }
                writer.Flush();
                sink.FlushFinalBlock();
                return Hex(hash.Hash);
            }
        }
    }

    private static string Hex(byte[] bytes) { return BitConverter.ToString(bytes).Replace("-", "").ToLowerInvariant(); }
    private static string FileDigest(string path)
    {
        AssertPlain(path);
        using (var sha = SHA256.Create())
        using (var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read))
            return Hex(sha.ComputeHash(file));
    }
    private static bool IsHash(string value)
    {
        return value != null && value.Length == 64 && value.All(c => "0123456789abcdef".IndexOf(c) >= 0);
    }
    private static bool Exists(string path)
    {
        try { File.GetAttributes(path); return true; }
        catch (FileNotFoundException) { return false; }
        catch (DirectoryNotFoundException) { return false; }
    }
    private static void AssertPlain(string path)
    {
        var ancestors = new Stack<string>();
        for (string p = path; !String.IsNullOrEmpty(p); p = Path.GetDirectoryName(p)) ancestors.Push(p);
        foreach (string p in ancestors)
        {
            try
            {
                if ((File.GetAttributes(p) & FileAttributes.ReparsePoint) != 0)
                    throw new IOException("Dwell cannot migrate linked or redirected profile files.");
            }
            catch (FileNotFoundException) { }
            catch (DirectoryNotFoundException) { }
        }
    }

    private static bool IsDerived(string name)
    {
        // Keep these in the untouched rollback folder, never migrate transient
        // runtime payloads or shortcut ownership into the new profile.
        return name.Equals("Runtime", StringComparison.OrdinalIgnoreCase) ||
               name.Equals("Installed", StringComparison.OrdinalIgnoreCase) ||
               name.Equals("start-menu-owner", StringComparison.OrdinalIgnoreCase);
    }
    private static Snapshot ReadTree(string root, bool content, bool legacy, bool ownMarker)
    {
        AssertPlain(root);
        if (!Directory.Exists(root)) throw new IOException("The Dwell profile is not a folder.");
        var snapshot = new Snapshot();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        ReadFolder(root, "", content, legacy, ownMarker, snapshot, seen);
        return snapshot;
    }
    private static void ReadFolder(string root, string relative, bool content, bool legacy, bool ownMarker, Snapshot result, HashSet<string> seen)
    {
        string folder = relative.Length == 0 ? root : Path.Combine(root, relative);
        AssertPlain(folder);
        foreach (string path in Directory.GetFileSystemEntries(folder))
        {
            string name = Path.GetFileName(path);
            if (relative.Length == 0 && legacy && IsDerived(name)) continue;
            if (relative.Length == 0 && name.Equals(MarkerName, StringComparison.OrdinalIgnoreCase))
            {
                if (ownMarker) continue;
                throw new IOException("A reserved Dwell migration file already exists; the old profile was left untouched.");
            }
            string rel = relative.Length == 0 ? name : Path.Combine(relative, name);
            if (!seen.Add(rel)) throw new IOException("The old profile contains conflicting file names.");
            AssertPlain(path);
            var attr = File.GetAttributes(path);
            if ((attr & FileAttributes.ReparsePoint) != 0) throw new IOException("The profile contains a linked file or folder.");
            if ((attr & FileAttributes.Directory) != 0)
            {
                result.Entries.Add(new Entry { Name = rel, Directory = true });
                ReadFolder(root, rel, content, legacy, ownMarker, result, seen);
            }
            else
            {
                var before = new FileInfo(path);
                long length = before.Length, ticks = before.LastWriteTimeUtc.Ticks;
                string digest = content ? FileDigest(path) : "";
                var after = new FileInfo(path);
                if (after.Length != length || after.LastWriteTimeUtc.Ticks != ticks)
                    throw new IOException("The old profile changed while it was being read. Close the other app and try again.");
                result.Entries.Add(new Entry { Name = rel, Bytes = length, Ticks = ticks, Digest = digest });
            }
        }
    }

    private sealed class Marker
    {
        internal string Mode, LegacyStamp, Content;
        internal int Files;
        internal long Bytes;
    }
    private static Marker ReadMarker(string root)
    {
        string path = Path.Combine(root, MarkerName);
        AssertPlain(path);
        if (!File.Exists(path) || new FileInfo(path).Length > 512)
            throw new IOException("A folder named Dwell already exists but is not a verified app profile. It was left untouched.");
        string[] l = File.ReadAllLines(path, Encoding.UTF8);
        int files; long bytes;
        if (l.Length != 6 || l[0] != MarkerHeader || (l[1] != "Fresh" && l[1] != "Copied") ||
            !IsHash(l[2]) || !IsHash(l[3]) ||
            !Int32.TryParse(l[4], NumberStyles.None, CultureInfo.InvariantCulture, out files) ||
            !Int64.TryParse(l[5], NumberStyles.None, CultureInfo.InvariantCulture, out bytes) ||
            files < 0 || bytes < 0)
            throw new IOException("The Dwell profile marker is not recognized. No data was overwritten.");
        return new Marker { Mode = l[1], LegacyStamp = l[2], Content = l[3], Files = files, Bytes = bytes };
    }
    private static void WriteMarker(string root, Marker marker)
    {
        string path = Path.Combine(root, MarkerName);
        using (var stream = new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.None))
        using (var writer = new StreamWriter(stream, new UTF8Encoding(false)))
        {
            writer.WriteLine(MarkerHeader); writer.WriteLine(marker.Mode); writer.WriteLine(marker.LegacyStamp);
            writer.WriteLine(marker.Content); writer.WriteLine(marker.Files.ToString(CultureInfo.InvariantCulture));
            writer.WriteLine(marker.Bytes.ToString(CultureInfo.InvariantCulture));
            writer.Flush(); stream.Flush(true);
        }
    }

    public static Outcome Prepare(string local)
    {
        return PrepareCore(local, null);
    }

    // Internal stage hook for deterministic interruption/race fixtures only.
    internal static Outcome PrepareCore(string local, Action<string> fixture)
    {
        if (String.IsNullOrEmpty(local) || !Path.IsPathRooted(local))
            throw new IOException("Windows did not supply its local app data folder.");
        local = Path.GetFullPath(local);
        AssertPlain(local);
        if (!Directory.Exists(local)) throw new IOException("Windows local app data folder is missing.");
        string old = Path.Combine(local, LegacyName), current = Path.Combine(local, CurrentName);
        AssertPlain(current);
        if (Exists(current))
        {
            if (!Directory.Exists(current)) throw new IOException("A file already uses the Dwell profile name. It was left untouched.");
            Marker marker = ReadMarker(current);
            bool oldPresent = Exists(old), changed = false;
            if (oldPresent)
            {
                // No overwrite or reimport on later runs, even if somebody used
                // an older executable in the meantime. Only inspect metadata.
                try
                {
                    changed = marker.Mode == "Fresh" ||
                              ReadTree(old, false, true, false).Fingerprint(false, false) != marker.LegacyStamp;
                }
                catch (IOException) { changed = true; }
                catch (UnauthorizedAccessException) { changed = true; }
            }
            return new Outcome(current, changed ? "LegacyChanged" : "Existing", marker.Files, marker.Bytes, oldPresent, changed);
        }
        bool hasOld = Exists(old);
        Snapshot initial = hasOld ? ReadTree(old, true, true, false) : new Snapshot();
        string stage = Path.Combine(local, "Dwell-migration-" + Guid.NewGuid().ToString("N"));
        if (Exists(stage)) throw new IOException("A migration staging name already exists.");
        Directory.CreateDirectory(stage);
        bool committed = false;
        try
        {
            foreach (Entry entry in initial.Entries.Where(e => e.Directory).OrderBy(e => e.Name.Length))
            {
                string target = Path.Combine(stage, entry.Name);
                AssertPlain(target);
                Directory.CreateDirectory(target);
            }
            foreach (Entry entry in initial.Entries.Where(e => !e.Directory))
            {
                string source = Path.Combine(old, entry.Name), target = Path.Combine(stage, entry.Name);
                AssertPlain(source); AssertPlain(target);
                Directory.CreateDirectory(Path.GetDirectoryName(target));
                File.Copy(source, target, false);
                if (new FileInfo(target).Length != entry.Bytes || FileDigest(target) != entry.Digest)
                    throw new IOException("A migrated file did not match its original. The old profile was kept.");
                File.SetLastWriteTimeUtc(target, new DateTime(entry.Ticks, DateTimeKind.Utc));
            }
            if (fixture != null) fixture("copied");
            Snapshot verified = ReadTree(stage, true, false, false);
            string content = initial.Fingerprint(true, true);
            if (verified.Fingerprint(true, true) != content)
                throw new IOException("The copied profile did not verify. The old profile was kept.");
            if (hasOld)
            {
                Snapshot after = ReadTree(old, true, true, false);
                if (after.Fingerprint(true, true) != content || after.Fingerprint(false, true) != initial.Fingerprint(false, true))
                    throw new IOException("The old profile changed during migration. No active profile was replaced.");
            }
            else if (Exists(old)) throw new IOException("An old profile appeared during migration. Both folders were kept.");
            var marker = new Marker
            { Mode = hasOld ? "Copied" : "Fresh", LegacyStamp = initial.Fingerprint(false, false), Content = content, Files = initial.Files, Bytes = initial.Bytes };
            WriteMarker(stage, marker);
            ReadMarker(stage);
            if (fixture != null) fixture("verified");
            AssertPlain(current); AssertPlain(stage);
            if (Exists(current)) throw new IOException("A Dwell profile appeared during migration. It was not overwritten.");
            // Same-volume directory rename publishes the entire verified tree in one step.
            Directory.Move(stage, current);
            committed = true;
            return new Outcome(current, hasOld ? "Migrated" : "Fresh", initial.Files, initial.Bytes, hasOld, false);
        }
        finally
        {
            if (!committed)
            {
                // Delete only our unique staging tree if no linked paths; never touch the legacy/current directories.
                try { if (Directory.Exists(stage)) { ReadTree(stage, false, false, true); Directory.Delete(stage, true); } }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
        }
    }

    public static string ResolveMigratedAdbPath(string local, string path)
    {
        // Only explicitly saved adb.exe under legacy Tools is remapped, and
        // only when the new copy matches all 3 exact vendor files. No external
        // path, old receipt field, or historic undo data is rewritten.
        if (String.IsNullOrEmpty(path) || !Path.IsPathRooted(path)) return path;
        try
        {
            local = Path.GetFullPath(local);
            string legacyTools = Path.Combine(local, LegacyName, "Tools");
            string newTools = Path.Combine(local, CurrentName, "Tools");
            string prefix = legacyTools.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar) + Path.DirectorySeparatorChar;
            string original = Path.GetFullPath(path);
            if (!original.StartsWith(prefix, StringComparison.OrdinalIgnoreCase) ||
                !Path.GetFileName(original).Equals("adb.exe", StringComparison.OrdinalIgnoreCase)) return path;
            string moved = Path.Combine(newTools, original.Substring(prefix.Length));
            AssertPlain(original); AssertPlain(moved);
            foreach (string name in new [] { "adb.exe", "AdbWinApi.dll", "AdbWinUsbApi.dll" })
            {
                string source = Path.Combine(Path.GetDirectoryName(original), name);
                string destination = Path.Combine(Path.GetDirectoryName(moved), name);
                if (!File.Exists(source) || !File.Exists(destination) || FileDigest(source) != FileDigest(destination))
                    return path;
            }
            return moved;
        }
        catch (IOException) { return path; }
        catch (UnauthorizedAccessException) { return path; }
        catch (ArgumentException) { return path; }
    }
}
