using Example.Core.Determinism;
using Gamesmiths.Forge.Core;

namespace Example.Core.Abilities;

/// <summary>A Forge entity as a simulation the kit's Record and Verify can check. SyncTest needs Forge's snapshots, which
/// 0.5.0 on NuGet does not have; its main branch does (FORGE_SNAPSHOTS).</summary>
/// <param name="apply">Turns one tick's input into effects or activations, before the entity ticks.</param>
public sealed class ForgeSim<TInput>(IForgeEntity entity, IReadOnlyList<string> attributes, Action<IForgeEntity, TInput> apply, double dt = 1.0 / 60)
    : IDeterministic<(object Entity, long Tick), TInput>
{
    long _tick;

#if FORGE_SNAPSHOTS
    public (object Entity, long Tick) Save() => (EntitySimulation.CaptureSnapshot(entity), _tick);
    public void Load((object Entity, long Tick) s) { EntitySimulation.RestoreSnapshot(entity, (EntitySnapshot)s.Entity); _tick = s.Tick; }
    void Tick() => EntitySimulation.Tick(entity, _tick, dt);
#else
    public (object Entity, long Tick) Save() => throw new NotSupportedException("Forge 0.5.0 cannot copy an entity's state");
    public void Load((object Entity, long Tick) state) => throw new NotSupportedException("Forge 0.5.0 cannot restore an entity's state");
    void Tick() { entity.EffectsManager.UpdateEffects(dt); entity.Abilities.UpdateAbilities(dt); }
#endif

    public void Step(TInput input) { apply(entity, input); _tick++; Tick(); }

    public ulong Checksum()
    {
        ulong hash = DeterminismCheck.Fnv1a(14695981039346656037, _tick);
        foreach (string name in attributes)
        {
            var a = entity.Attributes[name];
            hash = DeterminismCheck.Fnv1a(DeterminismCheck.Fnv1a(hash, a.CurrentValue), a.BaseValue);
        }
        return hash;
    }
}
