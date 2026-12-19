// Impact effects as one system (#416), the C# twin of impacts.gd: a hit on a surface plays that surface's particles, decal
// and sound, the surface found by Footsteps.SurfaceOf, so footsteps and hits read one table (a "surface" metadata, a
// GridMap item, a group or a PhysicsMaterial's name). Copy ci/godot/templates/audio/Footsteps.cs with it. Every kind of
// effect is capped: bursts beyond MaxBursts are skipped, decals and voices reuse the oldest; a cap of 0 turns that kind
// off. Put one in the level, at the origin, and call Hit from a ray's or a contact's result.
// .agents/skills/physics/SKILL.md.
#nullable enable
using System.Collections.Generic;
using Godot;

[GlobalClass]
public partial class Impacts : Node3D
{
    [Signal] public delegate void ImpactedEventHandler(StringName surface, Vector3 point);

    static readonly StringName Default = "default";

    /// <summary>A one-shot particle scene per surface (its root a GpuParticles3D or CpuParticles3D); "default" for anything else.</summary>
    [Export] public Godot.Collections.Dictionary<StringName, PackedScene> Particles { get; set; } = new();
    /// <summary>A decal texture per surface; none for surfaces that keep no mark.</summary>
    [Export] public Godot.Collections.Dictionary<StringName, Texture2D> Decals { get; set; } = new();
    /// <summary>A sound per surface, an AudioStreamRandomizer for variation.</summary>
    [Export] public Godot.Collections.Dictionary<StringName, AudioStream> Sounds { get; set; } = new();
    [Export] public float DecalSize { get; set; } = 0.3f;
    [Export] public float DecalDepth { get; set; } = 0.2f;
    [Export] public int MaxBursts { get; set; } = 16;
    [Export] public int MaxDecals { get; set; } = 32;
    [Export] public int MaxVoices { get; set; } = 8;

    readonly List<Node3D> _bursts = new();
    readonly List<Decal> _decals = new();
    int _nextDecal;
    readonly List<AudioStreamPlayer3D> _voices = new();
    int _nextVoice;

    /// <summary>The effects of a hit on collider at point (world), facing normal. Returns the surface.</summary>
    public StringName Hit(GodotObject? collider, Vector3 point, Vector3 normal)
    {
        var known = new HashSet<StringName>();
        foreach (var key in Particles.Keys) known.Add(key);
        foreach (var key in Decals.Keys) known.Add(key);
        foreach (var key in Sounds.Keys) known.Add(key);
        var surface = Footsteps.SurfaceOf(collider, point, known);
        var facing = Facing(normal);
        if (Pick(Particles, surface) is PackedScene scene) Burst(scene, new Transform3D(facing, point));
        if (Pick(Decals, surface) is Texture2D texture) PutDecal(texture, new Transform3D(facing, point));
        if (Pick(Sounds, surface) is AudioStream stream) Sound(stream, point);
        EmitSignal(SignalName.Impacted, surface, point);
        return surface;
    }

    /// <summary>Bursts playing now.</summary>
    public int BurstCount()
    {
        // A burst frees itself when it finishes.
        _bursts.RemoveAll(b => !IsInstanceValid(b));
        return _bursts.Count;
    }

    public int DecalCount() => _decals.Count;

    public int VoiceCount() => _voices.Count;

    static T? Pick<[MustBeVariant] T>(Godot.Collections.Dictionary<StringName, T> table, StringName surface) where T : GodotObject =>
        table.TryGetValue(surface, out var value) ? value : table.TryGetValue(Default, out var fallback) ? fallback : null;

    void Burst(PackedScene scene, Transform3D at)
    {
        if (BurstCount() >= MaxBursts) return;
        if (scene.Instantiate() is not Node3D burst) return;
        AddChild(burst);
        burst.GlobalTransform = at;
        if (burst is GpuParticles3D gpu)
        {
            gpu.OneShot = true;
            gpu.Emitting = true;
            gpu.Finished += gpu.QueueFree;
        }
        else if (burst is CpuParticles3D cpu)
        {
            cpu.OneShot = true;
            cpu.Emitting = true;
            cpu.Finished += cpu.QueueFree;
        }
        _bursts.Add(burst);
    }

    void PutDecal(Texture2D texture, Transform3D at)
    {
        if (MaxDecals <= 0) return;
        Decal decal;
        if (_decals.Count < MaxDecals)
        {
            decal = new Decal();
            AddChild(decal);
            _decals.Add(decal);
        }
        else
        {
            decal = _decals[_nextDecal];
            _nextDecal = (_nextDecal + 1) % _decals.Count;
        }
        decal.TextureAlbedo = texture;
        decal.Size = new Vector3(DecalSize, DecalDepth, DecalSize);
        decal.GlobalTransform = at;
    }

    void Sound(AudioStream stream, Vector3 point)
    {
        if (MaxVoices <= 0) return;
        AudioStreamPlayer3D voice;
        if (_voices.Count < MaxVoices)
        {
            voice = new AudioStreamPlayer3D();
            AddChild(voice);
            _voices.Add(voice);
        }
        else
        {
            voice = _voices[_nextVoice];
            _nextVoice = (_nextVoice + 1) % _voices.Count;
        }
        voice.GlobalPosition = point;
        voice.Stream = stream;
        voice.Play();
    }

    /// <summary>A basis whose Y is the normal: a Decal projects along its -Y, and a burst's +Y points out of the surface
    /// (aim its ParticleProcessMaterial's Direction at (0, 1, 0): the default, (1, 0, 0), sprays sideways).</summary>
    public static Basis Facing(Vector3 normal)
    {
        var up = normal.Length() > 0.001f ? normal.Normalized() : Vector3.Up;
        var side = Mathf.Abs(up.Dot(Vector3.Forward)) < 0.99f ? Vector3.Forward : Vector3.Right;
        var x = side.Cross(up).Normalized();
        return new Basis(x, up, x.Cross(up));
    }
}
