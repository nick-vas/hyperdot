using System;
using System.Threading.Tasks;
using Godot;

namespace Fixture.Sim;

// Every line of Deal must be reported, no line of Allowed.
public sealed class Cards
{
    readonly Godot.Collections.Array<int> deck = new() { 1, 2, 3 };
    readonly RandomNumberGenerator rng = new();
    readonly Vector2 facing = Vector2.Right;
    SceneTree tree = null!;

    public void Deal()
    {
        deck.Shuffle();
        var card = deck.PickRandom();
        GD.Randomize();
        rng.Randomize();
        var id = Guid.NewGuid();
        var now = Time.GetDatetimeStringFromSystem();
        var turned = facing.Rotated(0.1f);
        var a = facing.Angle();
        var b = Vector2.FromAngle(1);
        var timer = tree.CreateTimer(1.0);
        var node = tree.GetInstanceId();
        var thread = new System.Threading.Thread(Allowed);
        Task.Run(Allowed);
        Parallel.For(0, 3, i => { });
        var own = GetInstanceId();
        var utc = DateTimeOffset.UtcNow;
        Task.Delay(100);
        var (sin, cos) = MathF.SinCos(1f);
    }

    public void Allowed()
    {
        var roll = rng.RandiRange(1, 6);
        var next = GD.RandFromSeed(5);
        Shuffle(deck, rng);
        float heading = Mathf.LerpAngle(0f, 1f, 0.5f);  // a remainder and a product: exact
        float length = facing.Length();
        // deck.Shuffle() in a comment is fine
        var order = length;  // and so is deck.Shuffle() after code, or facing.Rotated(0.1f)
        var text = "press to deck.Shuffle()";
    }

    static ulong GetInstanceId() => 1;
    static void Shuffle(Godot.Collections.Array<int> cards, RandomNumberGenerator generator) { }
}
