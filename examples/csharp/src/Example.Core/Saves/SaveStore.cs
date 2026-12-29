using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Example.Core.Saves;

/// <summary>Where a loaded save came from, and what happened on the way.</summary>
public enum SaveSource { None, Primary, PendingWrite, Backup }

public enum SaveStatus
{
    /// <summary>Loaded (possibly migrated, possibly recovered from the backup or an interrupted write).</summary>
    Ok,
    /// <summary>No save exists yet: start a new game.</summary>
    Missing,
    /// <summary>Every copy is unreadable or fails its checksum. Nothing was overwritten.</summary>
    Corrupt,
    /// <summary>The save was written by a newer version of the game. Nothing was loaded or overwritten; Save refuses too.</summary>
    TooNew,
}

public sealed record SaveMeta(int Version, long Generation, DateTime SavedAtUtc, double PlayTimeSeconds, string Hash, IReadOnlyList<string> History);

public sealed record LoadResult(SaveStatus Status, JsonObject? Data, SaveMeta? Meta, SaveSource Source, IReadOnlyList<string> Notes);

/// <summary>Save refuses to replace a save from a newer version of the game: tell the player to update.</summary>
public sealed class SaveTooNewException(string message) : InvalidOperationException(message);

/// <summary>
/// A versioned, checksummed save file that survives power loss and old versions:
/// writes go to path.tmp, are flushed to disk, then replace path, keeping the previous save as path.bak;
/// loads use the save if it is valid, else the newer (by generation, not clock) of an interrupted write and the backup,
/// put that copy back in place (the damaged file is kept as path.corrupt-*), and migrate it one version at a time.
/// Plain .NET, no engine: Godot's FileAccess truncates the live file and never syncs it to disk, so in Godot pass
/// ProjectSettings.GlobalizePath("user://save.json").
/// </summary>
public sealed class SaveStore
{
    const int HistoryLength = 32;

    readonly string _path;
    readonly string _format;
    readonly bool _bareVersionOne;
    readonly int _currentVersion;
    readonly IReadOnlyDictionary<int, Func<JsonObject, JsonObject>> _migrations;
    List<string> _history = new();
    long _generation;

    /// <param name="migrations">Step from version v to v+1, for every v below currentVersion.</param>
    /// <param name="format">The game's own name for its save files, written into every save and checked on load, so another
    /// game's file (or any other JSON at the path) is refused instead of read.</param>
    /// <param name="bareVersionOne">Read a file without the envelope as version 1 data: only for a game whose first release
    /// wrote its saves without one. Off, such a file is not this game's save and loads as Corrupt.</param>
    public SaveStore(string path, int currentVersion, IReadOnlyDictionary<int, Func<JsonObject, JsonObject>> migrations,
        string format, bool bareVersionOne = false)
    {
        if (string.IsNullOrWhiteSpace(format)) throw new ArgumentException("A save format name is required", nameof(format));
        _path = path;
        _format = format;
        _bareVersionOne = bareVersionOne;
        _currentVersion = currentVersion;
        _migrations = migrations;
        for (int v = 1; v < currentVersion; v++)
            if (!migrations.ContainsKey(v)) throw new ArgumentException($"No migration from version {v} to {v + 1}");
    }

    public string PrimaryPath => _path;
    public string PendingPath => _path + ".tmp";
    public string BackupPath => _path + ".bak";

    /// <summary>Writes the save. Throws SaveTooNewException, and changes nothing, when a file of this save was written
    /// by a newer version of the game: tell the player to update. Throws IOException when such a file stays locked.</summary>
    public SaveMeta Save(JsonObject data, double playTimeSeconds, DateTime? nowUtc = null)
    {
        RefuseNewerFiles();
        string hash = Hash(data);
        var history = new List<string>(_history);
        if (history.Count == 0 || history[^1] != hash) history.Add(hash);
        if (history.Count > HistoryLength) history.RemoveRange(0, history.Count - HistoryLength);
        var meta = new SaveMeta(_currentVersion, _generation + 1, nowUtc ?? DateTime.UtcNow, playTimeSeconds, hash, history);
        var envelope = new JsonObject
        {
            ["format"] = _format,
            ["version"] = meta.Version,
            ["generation"] = meta.Generation,
            ["savedAtUtc"] = meta.SavedAtUtc.ToString("O"),
            ["playTimeSeconds"] = meta.PlayTimeSeconds,
            ["hash"] = hash,
            ["history"] = new JsonArray(history.Select(h => (JsonNode?)JsonValue.Create(h)).ToArray()),
            ["data"] = data.DeepClone(),
        };
        envelope["checksum"] = Checksum(envelope);           // over everything above, metadata included
        byte[] bytes = Encoding.UTF8.GetBytes(envelope.ToJsonString(new JsonSerializerOptions { WriteIndented = true }));

        Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(_path))!);
        using (var stream = new FileStream(PendingPath, FileMode.Create, FileAccess.Write, FileShare.None))
        {
            stream.Write(bytes);
            stream.Flush(flushToDisk: true);   // the bytes are on disk before the old save is touched
        }
        Retry(() =>
        {
            if (File.Exists(_path)) File.Replace(PendingPath, _path, BackupPath, ignoreMetadataErrors: true);
            else File.Move(PendingPath, _path);
        });
        SyncDirectory(Path.GetDirectoryName(Path.GetFullPath(_path))!);
        _history = history;
        _generation = meta.Generation;
        return meta;
    }

    /// <summary>
    /// Ends a cloud conflict: saves the copy the player chose (this device's or the other's) as a descendant of both, so the
    /// next sync goes one way on each device instead of asking again: this device uploads, the other downloads.
    /// </summary>
    public SaveMeta SaveResolved(JsonObject chosen, double playTimeSeconds, SaveMeta other, DateTime? nowUtc = null)
    {
        RefuseNewer("The other device's save", other);
        RefuseNewerFiles();
        foreach (string hash in other.History) if (!_history.Contains(hash)) _history.Add(hash);
        _generation = Math.Max(_generation, other.Generation);
        return Save(chosen, playTimeSeconds, nowUtc);
    }

    /// <summary>Load refuses these files too, but a game may save without loading, or a cloud client may bring one later.</summary>
    void RefuseNewerFiles()
    {
        foreach (string file in new[] { _path, PendingPath, BackupPath })
        {
            if (!File.Exists(file)) continue;
            if (Read(file).Meta is { } meta) RefuseNewer(file, meta);
        }
    }

    void RefuseNewer(string what, SaveMeta meta)
    {
        if (meta.Version > _currentVersion)
            throw new SaveTooNewException($"{what} was written by a newer version of the game ({meta.Version} > {_currentVersion})");
    }

    /// <summary>Antivirus and cloud-sync clients hold files open for a moment on Windows; Godot itself retries for this.</summary>
    static void Retry(Action action)
    {
        for (int attempt = 1; ; attempt++)
        {
            try { action(); return; }
            catch (IOException e) when (attempt < 10 && OperatingSystem.IsWindows() && e is not FileNotFoundException) { Thread.Sleep(20 * attempt); }
        }
    }

    /// <summary>Another program holds the file: a sharing or lock violation on Windows, EWOULDBLOCK from .NET's flock elsewhere
    /// (11 on Linux, 35 on macOS).</summary>
    static bool IsLocked(IOException e) =>
        OperatingSystem.IsWindows() ? (e.HResult & 0xFFFF) is 32 or 33 : e.HResult == (OperatingSystem.IsMacOS() ? 35 : 11);

    /// <summary>The save on disk cannot be read, so the next Save would make it the backup: call Load first, which puts the best copy
    /// back. Only looks. A save another device brought is not damaged, and keeps its own history until it is loaded.</summary>
    public bool IsDamaged() => File.Exists(_path) && Read(_path).Problem != null;

    /// <summary>
    /// The rename is only durable once the directory is synced (fsync(2)); .NET has no API for it, so call libc on Linux.
    /// Without it a power cut can undo the rename, which still leaves a consistent save and backup.
    /// </summary>
    static void SyncDirectory(string dir)
    {
        if (!OperatingSystem.IsLinux()) return;
        int fd = open(dir, 0x10000 /* O_RDONLY | O_DIRECTORY */);
        if (fd < 0) return;
        fsync(fd);
        close(fd);
    }

    [DllImport("libc", SetLastError = true)] static extern int open(string path, int flags);
    [DllImport("libc")] static extern int fsync(int fd);
    [DllImport("libc")] static extern int close(int fd);

    /// <summary>Loads the save, or the best copy left of it. Throws IOException, and changes nothing, when another program keeps
    /// the save locked, or a copy of it that is needed: it may be a newer save on its way in, so the backup is not put in its place. Try again.</summary>
    public LoadResult Load()
    {
        var notes = new List<string>();
        var valid = new List<(SaveSource Source, JsonObject Envelope, SaveMeta Meta)>();
        foreach (var (source, path) in new[] { (SaveSource.Primary, _path), (SaveSource.PendingWrite, PendingPath), (SaveSource.Backup, BackupPath) })
        {
            if (!File.Exists(path)) continue;
            JsonObject? envelope; SaveMeta? meta; string? problem;
            try { (envelope, meta, problem) = Read(path); }
            catch (IOException e) when (IsLocked(e) && valid.Count > 0 && valid[0].Source == SaveSource.Primary)
            {
                notes.Add($"{source}: locked by another program");      // the save itself is good, so nothing takes its place
                continue;
            }
            if (problem != null) { notes.Add($"{source}: {problem}"); continue; }
            if (meta!.Version > _currentVersion)
            {
                notes.Add($"{source}: written by a newer version ({meta.Version} > {_currentVersion})");
                return new LoadResult(SaveStatus.TooNew, null, meta, source, notes);
            }
            valid.Add((source, envelope!, meta));
        }
        if (valid.Count == 0)
        {
            bool anyFile = File.Exists(_path) || File.Exists(PendingPath) || File.Exists(BackupPath);
            return new LoadResult(anyFile ? SaveStatus.Corrupt : SaveStatus.Missing, null, null, SaveSource.None, notes);
        }

        // A valid save wins: a write that never got swapped in was never confirmed to the player. Without one, the highest
        // generation wins (a counter in the file: device clocks jump, and the backup and the pending write may disagree).
        var best = valid.FirstOrDefault(v => v.Source == SaveSource.Primary);
        if (best.Envelope == null) best = valid.OrderByDescending(v => v.Meta.Generation).ThenBy(v => v.Source).First();
        if (best.Source != SaveSource.Primary)
        {
            notes.Add($"recovered from {best.Source}");
            Restore(best.Source);
        }
        var data = (JsonObject)best.Envelope["data"]!.DeepClone();
        for (int v = best.Meta.Version; v < _currentVersion; v++)
        {
            data = _migrations[v](data);
            notes.Add($"migrated v{v} to v{v + 1}");
        }
        _history = best.Meta.History.ToList();
        _generation = best.Meta.Generation;
        return new LoadResult(SaveStatus.Ok, data, best.Meta, best.Source, notes);
    }

    /// <summary>
    /// Puts the recovered copy back as the save, so the next Save keeps a good backup instead of rotating the damaged file
    /// into it. The damaged save is kept beside it as path.corrupt-<time>, never deleted.
    /// </summary>
    void Restore(SaveSource from)
    {
        if (File.Exists(_path)) File.Move(_path, $"{_path}.corrupt-{DateTime.UtcNow:yyyyMMddTHHmmss}-{Guid.NewGuid():N}"[..^24]);
        if (from == SaveSource.PendingWrite) File.Move(PendingPath, _path);
        else File.Copy(BackupPath, _path);
        SyncDirectory(Path.GetDirectoryName(Path.GetFullPath(_path))!);
    }

    /// <summary>Reads one file. With bareVersionOne, a file without the envelope is a version 1 save from before envelopes
    /// existed; without it, such a file is not this game's save. A file that stays locked throws: what it holds is not known.</summary>
    (JsonObject? Envelope, SaveMeta? Meta, string? Problem) Read(string path)
    {
        JsonObject root;
        try
        {
            string text = "";
            Retry(() => text = File.ReadAllText(path));
            root = JsonNode.Parse(text) as JsonObject ?? throw new JsonException("not an object");
            _ = root.Count;                                  // a repeated key only throws (ArgumentException) once the object is used
        }
        catch (Exception e) when (e is JsonException or InvalidOperationException or ArgumentException || (e is IOException io && !IsLocked(io))) { return (null, null, $"unreadable ({e.Message})"); }

        // Version 1 had no envelope at all. Anything with an envelope field is an envelope, damaged or not: a flipped bit in
        // "format" must not turn a current save into a "legacy" one and migrate it into nonsense.
        if (_bareVersionOne && root["format"] is null && root["checksum"] is null && root["data"] is null && root["version"] is null)
        {
            var legacy = new JsonObject { ["data"] = root.DeepClone() };
            return (legacy, new SaveMeta(1, 0, File.GetLastWriteTimeUtc(path), 0, Hash(root), Array.Empty<string>()), null);
        }
        if (root["format"] is not JsonValue format || format.GetValueKind() != JsonValueKind.String || format.GetValue<string>() != _format)
            return (null, null, "not a save file of this game");
        try
        {
            string checksum = root["checksum"]!.GetValue<string>();
            root.Remove("checksum");
            if (Checksum(root) != checksum) return (null, null, "checksum mismatch");
            int version = root["version"]!.GetValue<int>();
            if (version > _currentVersion) return (root, NewerMeta(root, version, File.GetLastWriteTimeUtc(path), checksum), null);
            var data = root["data"] as JsonObject ?? throw new JsonException("no data");
            string hash = root["hash"]!.GetValue<string>();
            if (Hash(data) != hash) return (null, null, "data hash mismatch");
            var meta = new SaveMeta(
                version,
                root["generation"]?.GetValue<long>() ?? 0,      // saves from before v3.1 have none
                DateTime.Parse(root["savedAtUtc"]!.GetValue<string>(), null, System.Globalization.DateTimeStyles.RoundtripKind),
                root["playTimeSeconds"]!.GetValue<double>(),
                hash,
                root["history"]!.AsArray().Select(n => n!.GetValue<string>()).ToList());
            return (root, meta, null);
        }
        catch (Exception e) when (e is JsonException or InvalidOperationException or ArgumentException or NullReferenceException or FormatException)
        {
            return (null, null, $"damaged envelope ({e.Message})");
        }
    }

    /// <summary>What a whole file of a newer game says about itself. It may keep other fields than this game knows, so one that is
    /// missing or of another kind gets a stand-in, and the file never counts as damaged for it.</summary>
    static SaveMeta NewerMeta(JsonObject root, int version, DateTime written, string checksum)
    {
        static T Known<T>(JsonNode? node, T otherwise) => node is JsonValue value && value.TryGetValue(out T? found) ? found! : otherwise;
        var history = root["history"] as JsonArray ?? new JsonArray();
        return new SaveMeta(
            version,
            Known(root["generation"], 0L),
            DateTime.TryParse(Known(root["savedAtUtc"], ""), System.Globalization.CultureInfo.InvariantCulture, System.Globalization.DateTimeStyles.RoundtripKind, out var at) ? at : written,
            Known(root["playTimeSeconds"], 0.0),
            Known(root["hash"], checksum),      // never one that two different saves could share
            history.Select(n => Known(n, "")).Where(h => h != "").ToList());
    }

    /// <summary>Identity of the game data alone: what cloud sync compares and the history records.</summary>
    public static string Hash(JsonObject data) =>
        Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(data.ToJsonString()))).ToLowerInvariant();

    /// <summary>Integrity of the whole file: any changed byte in the metadata or the data fails it.</summary>
    static string Checksum(JsonObject envelopeWithoutChecksum) =>
        Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(envelopeWithoutChecksum.ToJsonString()))).ToLowerInvariant();
}

public enum SyncDecision { InSync, UploadLocal, DownloadCloud, Conflict }

/// <summary>
/// Local save versus the cloud copy, decided by lineage, not clocks: each save keeps the hashes of the saves it came from,
/// like a git branch. If the cloud copy is an ancestor of the local one, local is simply newer, and the other way round;
/// if neither descends from the other, both changed since they last agreed, and the player chooses.
/// </summary>
public static class CloudSync
{
    public static SyncDecision Decide(SaveMeta? local, SaveMeta? cloud)
    {
        if (local == null && cloud == null) return SyncDecision.InSync;
        if (cloud == null) return SyncDecision.UploadLocal;
        if (local == null) return SyncDecision.DownloadCloud;
        if (local.Hash == cloud.Hash) return SyncDecision.InSync;
        if (local.History.Contains(cloud.Hash)) return SyncDecision.UploadLocal;
        if (cloud.History.Contains(local.Hash)) return SyncDecision.DownloadCloud;
        return SyncDecision.Conflict;
    }
}
