using System.Text.Json; using System.Text.Json.Serialization;
using Chickensoft.LogicBlocks; using Chickensoft.SaveFileBuilder; using Chickensoft.SaveFileBuilder.Serialization;
using Example.Core.Phases; using Example.Core.Saves;
using Gamesmiths.Forge.Tags; using Gamesmiths.Forge.Attributes; using Gamesmiths.Forge.Effects; using Gamesmiths.Forge.Effects.Duration; using Gamesmiths.Forge.Effects.Magnitudes; using Gamesmiths.Forge.Effects.Modifiers; using Gamesmiths.Forge.Core; using Gamesmiths.Forge.Cues; using Gamesmiths.Forge.Abilities; using Gamesmiths.Forge.Events; using Gamesmiths.Forge.Statescript;
var flow = new RunFlow(1); var log = ""; using var b = flow.Bind(); b.OnOutput((in RunPhase.ShowGameOver _) => log = "over");
flow.Start<RunPhase.Serving>(); flow.Input(new RunPhase.Launch()); flow.Input(new RunPhase.BallLost()); Console.WriteLine($"@@ flow {flow.State!.GetType().Name} {log}");
string p = Path.Combine(Path.GetTempPath(), $"aot-{Environment.ProcessId}.json"); var f = new SaveFile(new SaveStoreIO(BreakoutSave.Open(p), () => 1), (IStreamSerializer)new JsonStreamSerializer(J.Default));
f.Save(new D(new B(5, 2), new A(0.5))); Console.WriteLine($"@@ save {f.Load<D>()}"); File.Delete(p);
var h = new Hero(new TagsManager(["a.b"]), new CuesManager());
h.EffectsManager.ApplyEffect(new Effect(new EffectData("Hit", new DurationData(DurationType.Instant), [new Modifier("Stats.Health", ModifierOperation.FlatBonus, new ModifierMagnitude(MagnitudeCalculationType.ScalableFloat, new ScalableFloat(-30)))]), new EffectOwnership(h, h)));
Console.WriteLine($"@@ forge health {h.Attributes["Stats.Health"].CurrentValue}");
public record B(int Score, int Level); public record A(double MusicVolume); public record D(B Best, A Settings);
[JsonSourceGenerationOptions(PropertyNamingPolicy = JsonKnownNamingPolicy.CamelCase)] [JsonSerializable(typeof(D))] public partial class J : JsonSerializerContext;
public class Stats : AttributeSet { public EntityAttribute Health { get; } public Stats() => Health = InitializeAttribute(nameof(Health), 100, 0, 100); }
public class Hero : IForgeEntity { public EntityAttributes Attributes { get; } public EntityTags Tags { get; } public EffectsManager EffectsManager { get; } public CuesManager CuesManager { get; } public EntityAbilities Abilities { get; } public EventManager Events { get; } = new(); public Variables SharedVariables { get; } = new();
 public Hero(TagsManager t, CuesManager c) { CuesManager = c; Attributes = new EntityAttributes(this, new Stats()); Tags = new EntityTags(new TagContainer(t)); EffectsManager = new EffectsManager(this, c); Abilities = new EntityAbilities(this); } }
