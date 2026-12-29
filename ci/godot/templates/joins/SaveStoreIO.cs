// Copy it beside SaveStore.cs. Needs the package Chickensoft.SaveFileBuilder, whose own file writer has no checksum and no backup.
using System.Text.Json.Nodes;
using Chickensoft.SaveFileBuilder.IO;

namespace Example.Core.Saves;

/// <summary>SaveFileBuilder serializes; SaveStore keeps the file. Give SaveFile no compressor: SaveStore reads the JSON.</summary>
public sealed class SaveStoreIO(SaveStore store, Func<double> playTimeSeconds) : IStreamIO
{
    /// <summary>What the last load found: show the player a Corrupt or TooNew save, never start a new game over it.</summary>
    public LoadResult? LastLoad { get; private set; }

    public bool Exists() => File.Exists(store.PrimaryPath) || File.Exists(store.PendingPath) || File.Exists(store.BackupPath);

    public Stream Read()
    {
        LastLoad = store.Load();
        if (LastLoad.Status != SaveStatus.Ok)
            throw new InvalidDataException($"{LastLoad.Status}: {string.Join("; ", LastLoad.Notes)}");
        return new MemoryStream(System.Text.Encoding.UTF8.GetBytes(LastLoad.Data!.ToJsonString()));
    }

    /// <summary>Throws InvalidOperationException, and changes nothing, when every copy on disk is damaged (see SetDamagedSaveAside)
    /// or, from SaveStore.Save itself, when one is from a newer version of the game.</summary>
    public void Write(Stream data)
    {
        // The game may never have tried to load, and a file damaged since would become the backup: Load puts the good copy back first.
        // Not otherwise: Load takes on the history of what it finds, and a save another device brought must stay a conflict.
        if (LastLoad == null || store.IsDamaged()) LastLoad = store.Load();
        if (LastLoad is { Status: SaveStatus.Corrupt })
            throw new InvalidOperationException("The save on disk is damaged. Ask the player, then call SetDamagedSaveAside");
        store.Save((JsonObject)JsonNode.Parse(data)!, playTimeSeconds());
    }

    /// <summary>
    /// For "Your save is damaged. Start a new game?", after the player says yes. Looks at the files again, and only if every copy is
    /// still unreadable renames them to *.corrupt-(time); nothing is deleted. Returns what is there now: Missing, start a new
    /// game; Ok, load it after all (another program held the file); TooNew, ask the player to update.
    /// </summary>
    public SaveStatus SetDamagedSaveAside()
    {
        LastLoad = store.Load();
        if (LastLoad.Status != SaveStatus.Corrupt) return LastLoad.Status;
        string mark = $".corrupt-{DateTime.UtcNow:yyyyMMddTHHmmss}-{Guid.NewGuid():N}"[..^24];
        foreach (string file in new[] { store.PrimaryPath, store.PendingPath, store.BackupPath })
            if (File.Exists(file)) File.Move(file, file + mark);
        LastLoad = store.Load();
        return LastLoad.Status;
    }

    public void Delete() => throw new NotSupportedException("SaveStore keeps the backup; delete a slot in the slot menu, with a confirmation");
}
