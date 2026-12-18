// An ambient soundscape (#417), the C# twin of soundscape.gd: beds that loop under everything, and one-shots at random
// times and places around the listener, so the place never sounds like a loop. .agents/skills/game-audio/space.md.
//
// Beds start at random points in their streams, so two layers of one length never line up the same way twice; each must
// loop (the import's Loop, or AudioStreamWav.LoopMode). One-shots take the oldest of Voices players, so they never stack
// more than that, and a hitch (a level load) plays one, not the ones it skipped.
#nullable enable
using System.Collections.Generic;
using Godot;

[GlobalClass]
public partial class Soundscape : Node3D
{
    [Signal] public delegate void PlayedEventHandler(AudioStream stream, Vector3 at);

    /// <summary>Looping beds (wind, a room tone, rain), non-positional.</summary>
    [Export] public Godot.Collections.Array<AudioStream> Beds { get; set; } = new();

    /// <summary>One-shots placed around the listener.</summary>
    [Export] public Godot.Collections.Array<AudioStream> OneShots { get; set; } = new();

    /// <summary>Set it to the game's ambience or SFX bus, so the volume settings reach it.</summary>
    [Export] public StringName Bus { get; set; } = "Master";

    /// <summary>Seconds between one-shots.</summary>
    [Export] public float IntervalMin { get; set; } = 4.0f;
    [Export] public float IntervalMax { get; set; } = 12.0f;

    /// <summary>Metres from the listener on the ground plane, and above the listener.</summary>
    [Export] public float DistanceMin { get; set; } = 5.0f;
    [Export] public float DistanceMax { get; set; } = 20.0f;
    [Export] public float HeightMin { get; set; } = 0.0f;
    [Export] public float HeightMax { get; set; } = 6.0f;

    /// <summary>How many one-shots can sound at once.</summary>
    [Export] public int Voices { get; set; } = 4;

    /// <summary>0 for a different soundscape each run; any other number repeats it (tests, replays).</summary>
    [Export] public ulong RandomSeed { get; set; }

    public RandomNumberGenerator Rng { get; } = new();
    public List<AudioStreamPlayer> BedPlayers { get; } = new();

    readonly List<AudioStreamPlayer3D> _voices = new();
    int _nextVoice;
    double _wait;

    public override void _Ready()
    {
        if (RandomSeed != 0) Rng.Seed = RandomSeed;
        else Rng.Randomize();
        foreach (AudioStream? stream in Beds)
        {
            if (stream == null) continue;
            var bed = new AudioStreamPlayer { Stream = stream, Bus = Bus };
            AddChild(bed);
            bed.Play(Rng.Randf() * (float)stream.GetLength());
            BedPlayers.Add(bed);
        }
        for (int i = 0; i < Voices; i++)
        {
            var voice = new AudioStreamPlayer3D { Bus = Bus };
            AddChild(voice);
            _voices.Add(voice);
        }
        _wait = Rng.RandfRange(IntervalMin, IntervalMax);
    }

    public override void _Process(double delta)
    {
        if (OneShots.Count == 0 || _voices.Count == 0) return;
        _wait -= delta;
        if (_wait > 0) return;
        // From now, not from when it was due: after a hitch (a level load) one one-shot plays, not a burst.
        _wait = Mathf.Max(_wait, 0) + Rng.RandfRange(IntervalMin, IntervalMax);
        AudioStream stream = OneShots[Rng.RandiRange(0, OneShots.Count - 1)];
        float angle = Rng.Randf() * Mathf.Tau;
        float distance = Rng.RandfRange(DistanceMin, DistanceMax);
        Vector3 at = Centre() + new Vector3(Mathf.Cos(angle) * distance, Rng.RandfRange(HeightMin, HeightMax), Mathf.Sin(angle) * distance);
        AudioStreamPlayer3D voice = _voices[_nextVoice];
        _nextVoice = (_nextVoice + 1) % _voices.Count;
        voice.GlobalPosition = at;
        voice.Stream = stream;
        voice.Play();
        EmitSignal(SignalName.Played, stream, at);
    }

    /// <summary>The listener's position: the AudioListener3D's, else the current camera's, else this node's.</summary>
    Vector3 Centre()
    {
        AudioListener3D? listener = GetViewport().GetAudioListener3D();
        if (listener != null) return listener.GlobalPosition;
        Camera3D? camera = GetViewport().GetCamera3D();
        return camera != null ? camera.GlobalPosition : GlobalPosition;
    }
}
