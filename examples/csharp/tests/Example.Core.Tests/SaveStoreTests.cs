using System.Text.Json.Nodes;
using Example.Core.Saves;
using Xunit;

namespace Example.Core.Tests;

public sealed class SaveStoreTests : IDisposable
{
    readonly string _dir = Directory.CreateTempSubdirectory("breakout-saves-").FullName;
    string SavePath => Path.Combine(_dir, "save.json");

    public void Dispose() => Directory.Delete(_dir, recursive: true);

    static JsonObject Current(int score, int level = 1) => new()
    {
        ["best"] = new JsonObject { ["score"] = score, ["level"] = level },
        ["settings"] = new JsonObject { ["musicVolume"] = 0.8 },
    };

    static string Golden(string name) => Path.Combine(AppContext.BaseDirectory, "Saves", "golden", name);

    [Fact]
    public void IsDamagedTellsAnUnreadableSaveFromAGoodOneAndFromNone()
    {
        var store = BreakoutSave.Open(SavePath);
        Assert.False(store.IsDamaged());
        store.Save(Current(900), 60);
        Assert.False(store.IsDamaged());
        File.WriteAllText(SavePath, "{ damaged");
        Assert.True(store.IsDamaged());
        Assert.Equal("{ damaged", File.ReadAllText(SavePath));       // it only looks
    }

    [Fact]
    public void SaveThenLoadGivesTheSameData()
    {
        BreakoutSave.Open(SavePath).Save(Current(900, 3), 60);
        var result = BreakoutSave.Open(SavePath).Load();
        Assert.Equal(SaveStatus.Ok, result.Status);
        Assert.Equal(SaveSource.Primary, result.Source);
        Assert.Equal(Current(900, 3).ToJsonString(), result.Data!.ToJsonString());
        Assert.False(File.Exists(SavePath + ".tmp"));
    }

    // Every released version's save, committed when it shipped, must still load.
    [Theory]
    [InlineData("v1.json", 1200, 0, 2)]   // N-2, from before envelopes
    [InlineData("v2.json", 2500, 4, 1)]   // N-1
    [InlineData("v3.json", 4100, 7, 0)]   // current
    public void EveryShippedVersionLoadsAndMigrates(string file, int score, int level, int migrations)
    {
        File.Copy(Golden(file), SavePath);
        var result = BreakoutSave.Open(SavePath).Load();
        Assert.Equal(SaveStatus.Ok, result.Status);
        Assert.Equal(score, result.Data!["best"]!["score"]!.GetValue<int>());
        Assert.Equal(level, result.Data!["best"]!["level"]!.GetValue<int>());
        Assert.Equal(migrations, result.Notes.Count(n => n.StartsWith("migrated")));
    }

    [Fact]
    public void AMigratedSaveIsWrittenBackAtTheCurrentVersion()
    {
        File.Copy(Golden("v1.json"), SavePath);
        var store = BreakoutSave.Open(SavePath);
        store.Save(store.Load().Data!, 0);
        var again = BreakoutSave.Open(SavePath).Load();
        Assert.Equal(BreakoutSave.CurrentVersion, again.Meta!.Version);
        Assert.Empty(again.Notes);
    }

    [Fact]
    public void ACorruptSaveFallsBackToTheBackup()
    {
        var store = BreakoutSave.Open(SavePath);
        store.Save(Current(100), 10);
        store.Save(Current(200), 20);                        // save.json.bak now holds score 100
        var bytes = File.ReadAllBytes(SavePath);
        bytes[bytes.Length / 2] ^= 0x20;                     // one flipped bit in the middle
        File.WriteAllBytes(SavePath, bytes);

        var result = BreakoutSave.Open(SavePath).Load();
        Assert.Equal(SaveStatus.Ok, result.Status);
        Assert.Equal(SaveSource.Backup, result.Source);
        Assert.Equal(100, result.Data!["best"]!["score"]!.GetValue<int>());
    }

    // Truncated at every byte (a write cut off by power loss): the loader never throws and never loads garbage.
    [Fact]
    public void TruncationAtEveryByteIsDetected()
    {
        var store = BreakoutSave.Open(SavePath);
        store.Save(Current(100), 10);
        store.Save(Current(200), 20);
        byte[] full = File.ReadAllBytes(SavePath);
        for (int length = 0; length < full.Length - 1; length++)
        {
            File.WriteAllBytes(SavePath, full[..length]);
            var result = BreakoutSave.Open(SavePath).Load();
            Assert.Equal(SaveStatus.Ok, result.Status);
            int score = result.Data!["best"]!["score"]!.GetValue<int>();
            Assert.True(score == 100 || (score == 200 && result.Source == SaveSource.Primary), $"length {length}: score {score} from {result.Source}");
        }
    }

    // A flipped bit anywhere (disk or transfer damage): either the copy is rejected, or what loads is exactly what was saved.
    [Fact]
    public void ABitFlipAnywhereIsDetected()
    {
        var store = BreakoutSave.Open(SavePath);
        store.Save(Current(100), 10);
        store.Save(Current(200), 20);
        byte[] original = File.ReadAllBytes(SavePath);
        string expected = Current(200).ToJsonString();
        for (int i = 0; i < original.Length; i++)
        {
            byte[] damaged = (byte[])original.Clone();
            damaged[i] ^= 0x04;
            File.WriteAllBytes(SavePath, damaged);
            var result = BreakoutSave.Open(SavePath).Load();
            if (result.Source == SaveSource.Primary) Assert.Equal(expected, result.Data!.ToJsonString());
            else Assert.Equal(100, result.Data!["best"]!["score"]!.GetValue<int>());
        }
    }

    [Fact]
    public void WithNoGoodCopyTheResultIsCorruptAndNothingIsOverwritten()
    {
        File.WriteAllText(SavePath, "{ \"format\": \"breakout-save\", \"version\": 3, ");
        var result = BreakoutSave.Open(SavePath).Load();
        Assert.Equal(SaveStatus.Corrupt, result.Status);
        Assert.Equal("{ \"format\": \"breakout-save\", \"version\": 3, ", File.ReadAllText(SavePath));
    }

    // The states an interrupted Save can leave (write tmp, flush, replace): see docs/saves.md for the whole table.
    static void LeaveAPendingWrite(string dir, string savePath, int score)
    {
        // A complete next save, flushed as save.json.tmp, that was never swapped in.
        var next = BreakoutSave.Open(Path.Combine(dir, "next.json"));
        File.Copy(savePath, Path.Combine(dir, "next.json"));
        next.Load();
        next.Save(Current(score), 30);
        File.Move(Path.Combine(dir, "next.json"), savePath + ".tmp");
    }

    [Fact]
    public void AValidSaveWinsOverAWriteThatWasNeverConfirmed()
    {
        var store = BreakoutSave.Open(SavePath);
        store.Save(Current(100), 10);
        LeaveAPendingWrite(_dir, SavePath, 300);
        var result = BreakoutSave.Open(SavePath).Load();
        Assert.Equal(SaveSource.Primary, result.Source);
        Assert.Equal(100, result.Data!["best"]!["score"]!.GetValue<int>());
    }

    // Windows ReplaceFile error 1177: the save is gone, the old one is the backup, the new one is still the tmp.
    [Fact]
    public void WithTheSaveGoneTheHigherGenerationWinsAndIsPutBack()
    {
        var store = BreakoutSave.Open(SavePath);
        store.Save(Current(100), 10, new DateTime(2030, 1, 1, 0, 0, 0, DateTimeKind.Utc));   // a clock set ahead
        store.Save(Current(200), 20, new DateTime(2030, 1, 1, 0, 0, 0, DateTimeKind.Utc));
        LeaveAPendingWrite(_dir, SavePath, 300);                                            // saved "earlier" by the clock
        File.Delete(SavePath);

        var result = BreakoutSave.Open(SavePath).Load();
        Assert.Equal(SaveSource.PendingWrite, result.Source);
        Assert.Equal(300, result.Data!["best"]!["score"]!.GetValue<int>());
        Assert.True(File.Exists(SavePath));
        Assert.False(File.Exists(SavePath + ".tmp"));
        Assert.Equal(SaveSource.Primary, BreakoutSave.Open(SavePath).Load().Source);
    }

    // Without putting the backup back, the next save would rotate the damaged file into .bak and lose the only good copy.
    [Fact]
    public void AfterARecoveryTheNextSaveStillHasAGoodBackup()
    {
        var store = BreakoutSave.Open(SavePath);
        store.Save(Current(100), 10);
        store.Save(Current(200), 20);
        File.WriteAllText(SavePath, "garbage");

        var recovered = BreakoutSave.Open(SavePath);
        Assert.Equal(100, recovered.Load().Data!["best"]!["score"]!.GetValue<int>());
        Assert.Single(Directory.GetFiles(_dir, "save.json.corrupt-*"));                       // kept, not deleted
        recovered.Save(Current(150), 15);

        File.WriteAllText(SavePath, "garbage again");
        var again = BreakoutSave.Open(SavePath).Load();
        Assert.Equal(SaveSource.Backup, again.Source);
        Assert.Equal(100, again.Data!["best"]!["score"]!.GetValue<int>());
    }
    [Fact]
    public void AHalfWrittenTmpIsIgnored()
    {
        BreakoutSave.Open(SavePath).Save(Current(100), 10);
        File.WriteAllText(SavePath + ".tmp", "{ \"format\": \"breakout-save\", \"ver");
        var result = BreakoutSave.Open(SavePath).Load();
        Assert.Equal(SaveSource.Primary, result.Source);
        Assert.Equal(100, result.Data!["best"]!["score"]!.GetValue<int>());
    }

    [Fact]
    public void ASwapCutBetweenItsTwoRenamesStillLoads()
    {
        var store = BreakoutSave.Open(SavePath);
        store.Save(Current(100), 10);
        File.Move(SavePath, SavePath + ".bak");              // the old save moved aside, the new one never arrived
        var result = BreakoutSave.Open(SavePath).Load();
        Assert.Equal(SaveStatus.Ok, result.Status);
        Assert.Equal(SaveSource.Backup, result.Source);
    }

    [Fact]
    public void ASaveFromANewerGameIsNeitherLoadedNorTouched()
    {
        var future = new SaveStore(SavePath, 4, new Dictionary<int, Func<JsonObject, JsonObject>>
        {
            [1] = BreakoutSave.Migrations[1], [2] = BreakoutSave.Migrations[2], [3] = d => d,
        }, BreakoutSave.Format, bareVersionOne: true);
        future.Save(Current(999), 99);
        string before = File.ReadAllText(SavePath);
        var result = BreakoutSave.Open(SavePath).Load();
        Assert.Equal(SaveStatus.TooNew, result.Status);
        Assert.Equal(99, result.Meta!.PlayTimeSeconds);
        Assert.Equal(future.Load().Meta!.Hash, result.Meta.Hash);     // cloud sync still sees the same save as the same
        Assert.Null(result.Data);
        Assert.Equal(before, File.ReadAllText(SavePath));
    }

    [Theory]
    [InlineData("", true)]
    [InlineData("", false)]                                  // a game that saves without loading first
    [InlineData(".tmp", false)]
    [InlineData(".bak", false)]
    public void SavingNeverReplacesASaveFromANewerGame(string where, bool loadFirst)
    {
        var future = new SaveStore(SavePath, 4, new Dictionary<int, Func<JsonObject, JsonObject>>
        {
            [1] = BreakoutSave.Migrations[1], [2] = BreakoutSave.Migrations[2], [3] = d => d,
        }, BreakoutSave.Format, bareVersionOne: true);
        future.Save(Current(999), 99);
        if (where != "") File.Move(SavePath, SavePath + where);
        string before = File.ReadAllText(SavePath + where);
        var store = BreakoutSave.Open(SavePath);
        if (loadFirst) store.Load();
        for (int i = 0; i < 2; i++) Assert.Throws<SaveTooNewException>(() => store.Save(Current(1), 1));
        Assert.Equal(before, File.ReadAllText(SavePath + where));
        Assert.Equal(where == "", File.Exists(SavePath));
    }

    /// <summary>A newer game may keep other fields beside the data; its save is newer, not damaged.</summary>
    [Theory]
    [InlineData("history")]
    [InlineData("playTimeSeconds")]
    [InlineData("hash")]
    [InlineData("savedAtUtc")]
    [InlineData("data")]
    public void ANewerSaveWithoutAFieldThisGameKnowsIsStillNewer(string field)
    {
        BreakoutSave.Open(SavePath).Save(Current(999), 99);
        var root = JsonNode.Parse(File.ReadAllText(SavePath))!.AsObject();
        root["version"] = 4;
        root.Remove(field);
        root.Remove("checksum");
        root["checksum"] = SaveStore.Hash(root);
        File.WriteAllText(SavePath, root.ToJsonString());
        string before = File.ReadAllText(SavePath);
        var store = BreakoutSave.Open(SavePath);
        Assert.Equal(SaveStatus.TooNew, store.Load().Status);
        Assert.Throws<SaveTooNewException>(() => store.Save(Current(1), 1));
        Assert.Equal(before, File.ReadAllText(SavePath));
    }

    [Fact]
    public void AGoodSaveLoadsWhileItsBackupIsLocked()
    {
        var store = BreakoutSave.Open(SavePath);
        store.Save(Current(100), 10);
        store.Save(Current(200), 20);
        using (new FileStream(SavePath + ".bak", FileMode.Open, FileAccess.ReadWrite, FileShare.None))
        {
            var result = BreakoutSave.Open(SavePath).Load();
            Assert.Equal(200, (int)result.Data!["best"]!["score"]!);
            Assert.Contains(result.Notes, n => n.Contains("locked"));
            Assert.Throws<IOException>(() => store.Save(Current(300), 30));
        }
    }

    [Fact]
    public void SavingFailsWhileAnotherProgramHoldsTheSave()
    {
        var store = BreakoutSave.Open(SavePath);
        store.Save(Current(100), 10);
        string before = File.ReadAllText(SavePath);
        using (new FileStream(SavePath, FileMode.Open, FileAccess.ReadWrite, FileShare.None))   // it may be bringing a newer save
            Assert.Throws<IOException>(() => store.Save(Current(101), 11));
        Assert.Equal(before, File.ReadAllText(SavePath));
        store.Save(Current(101), 11);
    }

    [Fact]
    public void LoadingNeverPutsTheBackupInPlaceOfALockedSave()
    {
        var store = BreakoutSave.Open(SavePath);
        store.Save(Current(100), 10);
        store.Save(Current(200), 20);
        string before = File.ReadAllText(SavePath);
        using (new FileStream(SavePath, FileMode.Open, FileAccess.ReadWrite, FileShare.None))
            Assert.Throws<IOException>(() => BreakoutSave.Open(SavePath).Load());
        Assert.Equal(before, File.ReadAllText(SavePath));
        Assert.Equal(200, (int)BreakoutSave.Open(SavePath).Load().Data!["best"]!["score"]!);
    }

    [Theory]
    [InlineData("")]
    [InlineData(".tmp")]
    [InlineData(".bak")]
    public void AFileWithARepeatedKeyIsDamagedAndDoesNotStopSaving(string where)
    {
        File.WriteAllText(SavePath + where, "{\"format\":\"a\",\"format\":\"b\"}");
        var store = BreakoutSave.Open(SavePath);
        Assert.Equal(SaveStatus.Corrupt, store.Load().Status);
        store.Save(Current(1), 1);
        Assert.Equal(SaveStatus.Ok, store.Load().Status);
    }

    [Fact]
    public void AConflictWithASaveFromANewerGameCannotBeResolvedHere()
    {
        var store = BreakoutSave.Open(SavePath);
        var mine = store.Save(Current(100), 10);
        string before = File.ReadAllText(SavePath);
        Assert.Throws<SaveTooNewException>(() => store.SaveResolved(Current(100), 10, mine with { Version = 4, Hash = "x", History = ["x"] }));
        Assert.Equal(before, File.ReadAllText(SavePath));
        Assert.DoesNotContain("x", store.Save(Current(101), 11).History);   // nothing of the other save was taken over
    }

    [Fact]
    public void AMissingMigrationIsRefusedAtStartup() =>
        Assert.Throws<ArgumentException>(() => new SaveStore(SavePath, 3, new Dictionary<int, Func<JsonObject, JsonObject>> { [1] = d => d }, BreakoutSave.Format));

    [Fact]
    public void AFormatNameIsRequired() =>
        Assert.Throws<ArgumentException>(() => new SaveStore(SavePath, 1, new Dictionary<int, Func<JsonObject, JsonObject>>(), " "));

    [Fact]
    public void WithoutBareVersionOneAFileWithoutTheEnvelopeIsNotThisGamesSave()
    {
        // A game that always wrote the envelope: any other JSON object at its path is refused, and left as it is.
        File.WriteAllText(SavePath, "{\"highScore\": 1200, \"levelsCleared\": 2}");
        string before = File.ReadAllText(SavePath);
        var result = new SaveStore(SavePath, 1, new Dictionary<int, Func<JsonObject, JsonObject>>(), "another-game").Load();
        Assert.Equal(SaveStatus.Corrupt, result.Status);
        Assert.Null(result.Data);
        Assert.Contains(result.Notes, n => n.Contains("not a save file of this game"));
        Assert.Equal(before, File.ReadAllText(SavePath));
    }

    [Fact]
    public void AnotherGamesFormatIsRefused()
    {
        BreakoutSave.Open(SavePath).Save(Current(100), 10);
        var result = new SaveStore(SavePath, BreakoutSave.CurrentVersion, BreakoutSave.Migrations, "another-game").Load();
        Assert.Equal(SaveStatus.Corrupt, result.Status);
    }

    [Fact]
    public void NoSaveMeansANewGame() =>
        Assert.Equal(SaveStatus.Missing, BreakoutSave.Open(SavePath).Load().Status);

    [Fact]
    public void CloudSyncDecidesByLineageNotClocks()
    {
        var pc = BreakoutSave.Open(Path.Combine(_dir, "pc.json"));
        var a = pc.Save(Current(100), 10);
        File.Copy(Path.Combine(_dir, "pc.json"), Path.Combine(_dir, "deck.json"));
        var deck = BreakoutSave.Open(Path.Combine(_dir, "deck.json"));
        deck.Load();

        Assert.Equal(SyncDecision.InSync, CloudSync.Decide(a, a));
        Assert.Equal(SyncDecision.UploadLocal, CloudSync.Decide(a, null));

        // The PC plays on: the cloud copy (a) is its ancestor, so the PC is newer, whatever the clocks say.
        var b = pc.Save(Current(200), 20, new DateTime(2000, 1, 1, 0, 0, 0, DateTimeKind.Utc));
        Assert.Equal(SyncDecision.UploadLocal, CloudSync.Decide(b, a));
        Assert.Equal(SyncDecision.DownloadCloud, CloudSync.Decide(a, b));

        // The Deck also played on from (a): both changed since they last agreed.
        var c = deck.Save(Current(150), 15);
        Assert.Equal(SyncDecision.Conflict, CloudSync.Decide(b, c));

        // Same moment, different contents is still a conflict.
        var d = deck.Save(Current(151), 15, b.SavedAtUtc);
        Assert.Equal(SyncDecision.Conflict, CloudSync.Decide(b, d));
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public void AResolvedConflictSyncsOneWayOnBothDevices(bool keepThisDevice)
    {
        // Both devices start from the same save, then each plays offline.
        var pc = BreakoutSave.Open(Path.Combine(_dir, "pc.json"));
        pc.Save(Current(100), 10);
        File.Copy(Path.Combine(_dir, "pc.json"), Path.Combine(_dir, "deck.json"));
        var deck = BreakoutSave.Open(Path.Combine(_dir, "deck.json"));
        deck.Load();
        var onPc = pc.Save(Current(200), 20);
        var onDeck = deck.Save(Current(150), 15);   // the Deck synced first: the cloud holds this one
        Assert.Equal(SyncDecision.Conflict, CloudSync.Decide(onPc, onDeck));

        // The player chooses on the PC.
        var resolved = keepThisDevice ? pc.SaveResolved(Current(200), 20, onDeck) : pc.SaveResolved(Current(150), 15, onDeck);

        // Keeping the PC's: the PC uploads and the Deck downloads. Keeping the Deck's: the PC now holds what the cloud holds.
        Assert.Equal(keepThisDevice ? SyncDecision.UploadLocal : SyncDecision.InSync, CloudSync.Decide(resolved, onDeck));
        Assert.Equal(keepThisDevice ? SyncDecision.DownloadCloud : SyncDecision.InSync, CloudSync.Decide(onDeck, resolved));
        Assert.Equal(keepThisDevice ? 200 : 150, (int)pc.Load().Data!["best"]!["score"]!);
        Assert.True(resolved.Generation > onDeck.Generation);
    }
}
