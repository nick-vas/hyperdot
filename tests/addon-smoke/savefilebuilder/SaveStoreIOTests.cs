// SaveStoreIO.cs with the real package, run by Invoke-AddonSmoke.ps1 in a copy of Example.Core and its tests.
using System.Text.Json;
using System.Text.Json.Serialization;
using Chickensoft.SaveFileBuilder;
using Chickensoft.SaveFileBuilder.Serialization;
using Example.Core.Saves;
using Xunit;

namespace Example.Core.Tests;

public sealed record Best(int Score, int Level);
public sealed record AudioSettings(double MusicVolume);
public sealed record SaveData(Best Best, AudioSettings Settings);

[JsonSourceGenerationOptions(PropertyNamingPolicy = JsonKnownNamingPolicy.CamelCase)]
[JsonSerializable(typeof(SaveData))]
public sealed partial class SaveJson : JsonSerializerContext;

public sealed class SaveStoreIOTests : IDisposable
{
    readonly string _dir = Directory.CreateTempSubdirectory("sfb-").FullName;
    string SavePath => Path.Combine(_dir, "save.json");
    public void Dispose() => Directory.Delete(_dir, recursive: true);

    (SaveFile File, SaveStoreIO Io) Open()
    {
        var io = new SaveStoreIO(BreakoutSave.Open(SavePath), () => 60);
        return (new SaveFile(io, (IStreamSerializer)new JsonStreamSerializer(SaveJson.Default)), io);
    }
    static SaveData Data(int score) => new(new Best(score, 3), new AudioSettings(0.5));

    [Fact]
    public void RoundTripsWithTheKitsEnvelopeAndBackup()
    {
        var (file, _) = Open();
        file.Save(Data(100)); file.Save(Data(200));
        Assert.Equal(Data(200), Open().File.Load<SaveData>());
        Assert.True(File.Exists(SavePath + ".bak"));
        Assert.Equal(SaveStatus.Ok, BreakoutSave.Open(SavePath).Load().Status);
    }

    [Theory]
    [InlineData("v1.json", 1200, 0)]
    [InlineData("v2.json", 2500, 4)]
    [InlineData("v3.json", 4100, 7)]
    public void EveryShippedVersionLoadsThroughSaveFileBuilder(string golden, int score, int level)
    {
        File.Copy(Path.Combine(AppContext.BaseDirectory, "Saves", "golden", golden), SavePath);
        Assert.Equal(new Best(score, level), Open().File.Load<SaveData>()!.Best);
    }

    [Fact]
    public void AFlippedBitFallsBackToTheBackup()
    {
        var (file, _) = Open();
        file.Save(Data(100)); file.Save(Data(200));
        var bytes = File.ReadAllBytes(SavePath); bytes[bytes.Length / 2] ^= 0x20; File.WriteAllBytes(SavePath, bytes);
        var (again, io) = Open();
        Assert.Equal(100, again.Load<SaveData>()!.Best.Score);
        Assert.Equal(SaveSource.Backup, io.LastLoad!.Source);
    }

    /// <summary>SaveFileBuilder wraps what SaveStoreIO throws in its own SaveException.</summary>
    static void AssertRefused(Action save) => Assert.IsAssignableFrom<InvalidOperationException>(Assert.Throws<SaveException>(save).InnerException);

    /// <summary>A save that version 4 of the game wrote; this game is at version 3. Returns its bytes.</summary>
    byte[] WriteNewerSave()
    {
        new SaveStore(SavePath, 4, new Dictionary<int, Func<System.Text.Json.Nodes.JsonObject, System.Text.Json.Nodes.JsonObject>>
            { [1] = o => o, [2] = o => o, [3] = o => o }, BreakoutSave.Format).Save(new(), 1);
        return File.ReadAllBytes(SavePath);
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]                        // the game saves without loading first
    public void ANewerSaveIsReportedAndNeverOverwritten(bool loadFirst)
    {
        byte[] before = WriteNewerSave();
        var (file, io) = Open();
        if (loadFirst)
        {
            Assert.ThrowsAny<Exception>(() => file.Load<SaveData>());
            Assert.Equal(SaveStatus.TooNew, io.LastLoad!.Status);
        }
        for (int i = 0; i < 2; i++) AssertRefused(() => file.Save(Data(1)));
        Assert.Equal(SaveStatus.TooNew, io.SetDamagedSaveAside());     // it is not damaged, so it stays
        Assert.Equal(before, File.ReadAllBytes(SavePath));
    }

    [Fact]
    public void ANewerSaveThatArrivesWhileTheGameRunsIsNotOverwritten()
    {
        var (file, _) = Open();
        file.Save(Data(100));
        File.Delete(SavePath);
        byte[] before = WriteNewerSave();      // a cloud client
        AssertRefused(() => file.Save(Data(200)));
        Assert.Equal(before, File.ReadAllBytes(SavePath));
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public void ADamagedSaveIsReplacedOnlyAfterThePlayerAgrees(bool loadFirst)
    {
        File.WriteAllText(SavePath, "{ damaged"); File.WriteAllText(SavePath + ".bak", "");
        var (file, io) = Open();
        if (loadFirst) Assert.ThrowsAny<Exception>(() => file.Load<SaveData>());
        for (int i = 0; i < 2; i++) AssertRefused(() => file.Save(Data(1)));
        Assert.Equal("{ damaged", File.ReadAllText(SavePath));

        Assert.Equal(SaveStatus.Missing, io.SetDamagedSaveAside());
        file.Save(Data(1)); file.Save(Data(2));
        Assert.Equal(Data(2), Open().File.Load<SaveData>());
        File.Delete(SavePath);
        Assert.Equal(Data(1), Open().File.Load<SaveData>());           // the backup is a good save, not the damaged one
        Assert.Equal(["", "{ damaged"], Directory.GetFiles(_dir, "*.corrupt-*").Select(File.ReadAllText).Order());
    }

    [Fact]
    public void ASaveDamagedWhileTheGameRunsNeverBecomesTheBackup()
    {
        var (file, _) = Open();
        file.Save(Data(100)); file.Save(Data(200));
        file.Load<SaveData>();
        File.WriteAllText(SavePath, "{ damaged");
        file.Save(Data(300));
        Assert.Equal(300, Open().File.Load<SaveData>()!.Best.Score);
        File.Delete(SavePath);
        Assert.Equal(100, Open().File.Load<SaveData>()!.Best.Score);
    }

    [Fact]
    public void ASaveFromAnotherDeviceStaysAConflict()
    {
        var (file, _) = Open();
        file.Save(Data(100));
        string elsewhere = Path.Combine(_dir, "other.json");
        new SaveFile(new SaveStoreIO(BreakoutSave.Open(elsewhere), () => 60), (IStreamSerializer)new JsonStreamSerializer(SaveJson.Default)).Save(Data(999));
        File.Copy(elsewhere, SavePath, overwrite: true);       // a cloud client, while the game runs
        SaveMeta cloud = BreakoutSave.Open(elsewhere).Load().Meta!;
        file.Save(Data(200));
        Assert.Equal(SyncDecision.Conflict, CloudSync.Decide(BreakoutSave.Open(SavePath).Load().Meta, cloud));
    }

    [Fact]
    public void ASaveThatCanBeReadAfterAllIsNotSetAside()
    {
        Open().File.Save(Data(100));
        byte[] good = File.ReadAllBytes(SavePath);
        File.WriteAllText(SavePath, "");       // as another program that holds the file makes it look
        var (file, io) = Open();
        Assert.ThrowsAny<Exception>(() => file.Load<SaveData>());
        Assert.Equal(SaveStatus.Corrupt, io.LastLoad!.Status);
        File.WriteAllBytes(SavePath, good);
        Assert.Equal(SaveStatus.Ok, io.SetDamagedSaveAside());
        Assert.Equal(100, file.Load<SaveData>()!.Best.Score);
    }

    static SaveFile Plain(string path) => new(new Chickensoft.SaveFileBuilder.IO.FileStreamIO(path), (IStreamSerializer)new JsonStreamSerializer(SaveJson.Default));

    [Fact]
    public void WithoutTheJoinAFlippedDigitLoadsAsTruth()
    {
        string plain = Path.Combine(_dir, "plain.json");
        var file = Plain(plain);
        file.Save(Data(100));
        File.WriteAllText(plain, File.ReadAllText(plain).Replace("100", "900"));
        Assert.Equal(900, Plain(plain).Load<SaveData>()!.Best.Score);
    }
}
