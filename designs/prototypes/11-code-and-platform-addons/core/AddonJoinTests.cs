using System.Text.Json;
using System.Text.Json.Serialization;
using Chickensoft.LogicBlocks;
using Chickensoft.SaveFileBuilder;
using Chickensoft.SaveFileBuilder.Serialization;
using Example.Core.Abilities;
using Example.Core.Determinism;
using Example.Core.Phases;
using Example.Core.Saves;
using Gamesmiths.Forge.Abilities;
using Gamesmiths.Forge.Attributes;
using Gamesmiths.Forge.Core;
using Gamesmiths.Forge.Cues;
using Gamesmiths.Forge.Effects;
using Gamesmiths.Forge.Effects.Duration;
using Gamesmiths.Forge.Effects.Magnitudes;
using Gamesmiths.Forge.Effects.Modifiers;
using Gamesmiths.Forge.Effects.Periodic;
using Gamesmiths.Forge.Events;
using Gamesmiths.Forge.Statescript;
using Gamesmiths.Forge.Tags;
using DeterministicRandom = Example.Core.Determinism.DeterministicRandom;   // Forge's main branch has one too
using Xunit;

namespace Example.Core.Tests;

public sealed record Best(int Score, int Level);
public sealed record AudioSettings(double MusicVolume);
public sealed record SaveData(Best Best, AudioSettings Settings);

[JsonSourceGenerationOptions(PropertyNamingPolicy = JsonKnownNamingPolicy.CamelCase)]
[JsonSerializable(typeof(SaveData))]
public sealed partial class SaveJson : JsonSerializerContext;

public sealed class SaveFileBuilderJoinTests : IDisposable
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
    static void AssertRefused(Action save) => Assert.IsType<InvalidOperationException>(Assert.Throws<SaveException>(save).InnerException);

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

public sealed class RunFlowTests
{
    [Fact]
    public void PlayPauseAndGameOver()
    {
        var log = new List<string>();
        using var flow = new RunFlow(lives: 2);
        using var b = flow.Bind();
        b.OnOutput((in RunPhase.ShowServe s) => log.Add($"serve {s.LivesLeft}"));
        b.OnOutput((in RunPhase.SetPaused p) => log.Add($"paused {p.On}"));
        b.OnOutput((in RunPhase.ShowGameOver _) => log.Add("over"));
        flow.Start<RunPhase.Serving>();
        flow.Input(new RunPhase.BallLost());      // ignored: no ball in play
        flow.Input(new RunPhase.Launch());
        flow.Input(new RunPhase.TogglePause());
        flow.Input(new RunPhase.BallLost());      // ignored while paused
        flow.Input(new RunPhase.TogglePause());
        flow.Input(new RunPhase.BallLost());
        flow.Input(new RunPhase.Launch());
        flow.Input(new RunPhase.BallLost());
        Assert.IsType<RunPhase.GameOver>(flow.State);
        Assert.Equal(["serve 2", "paused True", "paused False", "serve 1", "over"], log);
    }
}

public sealed class ForgeJoinTests
{
    sealed class HeroAttributes : AttributeSet
    {
        public EntityAttribute Health { get; }
        public HeroAttributes() => Health = InitializeAttribute(nameof(Health), 100, 0, 100);
    }

    sealed class Hero : IForgeEntity
    {
        public EntityAttributes Attributes { get; }
        public EntityTags Tags { get; }
        public EffectsManager EffectsManager { get; }
        public CuesManager CuesManager { get; }
        public EntityAbilities Abilities { get; }
        public EventManager Events { get; } = new();
        public Variables SharedVariables { get; } = new();
        public Hero(TagsManager tags, CuesManager cues)
        {
            CuesManager = cues;
            Attributes = new EntityAttributes(this, new HeroAttributes());
            Tags = new EntityTags(new TagContainer(tags));
            EffectsManager = new EffectsManager(this, cues);
            Abilities = new EntityAbilities(this);
        }
    }

    enum Cmd { None, Burn, Heal, Random }

    static EffectData Effect(string name, float amount, DurationData duration, float? period = null) => new(name, duration,
        [new Modifier("HeroAttributes.Health", ModifierOperation.FlatBonus, new ModifierMagnitude(MagnitudeCalculationType.ScalableFloat, new ScalableFloat(amount)))],
        periodicData: period is { } p ? new PeriodicData(new ScalableFloat(p), true, PeriodInhibitionRemovedPolicy.ResetPeriod) : null);

    static readonly EffectData Burning = Effect("Burning", -5, new DurationData(DurationType.HasDuration,
        new ModifierMagnitude(MagnitudeCalculationType.ScalableFloat, new ScalableFloat(1.5f))), 0.25f);
    static readonly EffectData Heal = Effect("Heal", 7, new DurationData(DurationType.Instant));

    static ForgeSim<Cmd> Sim(Random? leak = null)
    {
        var hero = new Hero(new TagsManager(["cue.burn"]), new CuesManager());
        return new ForgeSim<Cmd>(hero, ["HeroAttributes.Health"], (e, cmd) =>
        {
            if (cmd == Cmd.Burn) e.EffectsManager.ApplyEffect(new Effect(Burning, new EffectOwnership(e, e)));
            if (cmd == Cmd.Heal || (leak != null && leak.Next(4) == 0)) e.EffectsManager.ApplyEffect(new Effect(Heal, new EffectOwnership(e, e)));
        });
    }

    static Cmd[] Inputs(int ticks)
    {
        var rng = new DeterministicRandom(7);
        return Enumerable.Range(0, ticks).Select(_ => rng.Next(40) switch { 0 => Cmd.Burn, 1 or 2 => Cmd.Heal, _ => Cmd.None }).ToArray();
    }

    [Fact]
    public void AReplayMatches() => Assert.Null(DeterminismCheck.Verify(Sim(), DeterminismCheck.Record(Sim(), Inputs(1800))));

    [Fact]
    public void TheInputsReallyMoveHealth()
    {
        var sim = Sim(); var seen = new HashSet<ulong>(); var hero = new HashSet<int>();
        foreach (var i in Inputs(1800)) { sim.Step(i); seen.Add(sim.Checksum()); }
        Assert.Equal(1800, seen.Count);
        var s2 = DeterminismCheck.Record(Sim(), Inputs(1800)); var none = DeterminismCheck.Record(Sim(), new Cmd[1800]);
        Assert.NotEqual(s2.Checksums[600], none.Checksums[600]);
    }

    [Fact]
    public void ARandomNumberOutsideTheInputsIsCaught()
    {
        var shared = new Random(1);
        Assert.NotNull(DeterminismCheck.Verify(Sim(shared), DeterminismCheck.Record(Sim(shared), Inputs(1800))));
    }

#if FORGE_SNAPSHOTS
    [Theory]
    [InlineData(1)]
    [InlineData(7)]
    public void AForgeEntityPassesTheKitsSyncTest(int depth)
    {
        var sim = Sim();
        Assert.Null(DeterminismCheck.SyncTest(sim, Inputs(1800), depth));
    }

    [Fact]
    public void ARandomNumberOutsideTheSnapshotIsCaught() =>
        Assert.NotNull(DeterminismCheck.SyncTest(Sim(new Random(1)), Inputs(1800), 7));
#endif
}
