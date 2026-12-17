using Example.Core.Platformer;

namespace Example.Core.Feel;

/// <summary>
/// A window in which a move may be cut short by another: from tick <see cref="From"/> to tick <see cref="To"/> of the
/// move, both counted from its first tick (0) and both included.
/// </summary>
/// <param name="Into">The move it may switch to (a dodge, a jump, the next hit of a combo).</param>
/// <param name="From">The first tick the switch is allowed.</param>
/// <param name="To">The last tick the switch is allowed.</param>
public sealed record CancelWindow(string Into, int From, int To);

/// <summary>
/// A move's frame data, in physics ticks (fighting games' startup, active and recovery frames), and the windows in which
/// another move may cancel it. As data, so a designer tunes it in a table and a test reads the same numbers the game
/// plays. The animation shows the move; this decides when it may end early.
/// </summary>
public sealed record MoveData(string Name, int Startup, int Active, int Recovery, IReadOnlyList<CancelWindow> Cancels)
{
    /// <summary>The windows; empty when frame data leaves them out (JSON without "Cancels" gives null here).</summary>
    public IReadOnlyList<CancelWindow> Cancels { get; init; } = Cancels ?? [];

    /// <summary>The move's length in ticks; on the tick after its last it is over and the character is free.</summary>
    public int Length => Startup + Active + Recovery;

    /// <summary>True on the ticks the move can hit: after startup, before recovery.</summary>
    public bool IsActive(int tick) => tick >= Startup && tick < Startup + Active;
}

/// <summary>
/// Plays moves from <see cref="MoveData"/> and decides when a requested move starts: at once when the character is free,
/// inside a cancel window of the move playing, or, through an <see cref="InputBuffer"/>, on the first tick either
/// becomes true after the press. A press is spent when it starts a move, so one press is one move. Call
/// <see cref="Tick"/> once per physics tick with this tick's press (not "is held"), as the jump in
/// <c>Forgiveness.cs</c> does.
/// </summary>
public sealed class MoveRunner
{
    readonly IReadOnlyDictionary<string, MoveData> _moves;
    readonly Dictionary<string, InputBuffer> _buffers = new();

    /// <param name="moves">Every move the character has, by name.</param>
    /// <param name="bufferTicks">How long a press is kept: 0.2 s, Levelhead's buffer, is 12 ticks at 60 Hz.</param>
    public MoveRunner(IEnumerable<MoveData> moves, int bufferTicks)
    {
        _moves = moves.ToDictionary(m => m.Name);
        foreach (var name in _moves.Keys) _buffers[name] = new InputBuffer(bufferTicks);
    }

    /// <summary>The move playing, or null when the character is free.</summary>
    public MoveData? Current { get; private set; }

    /// <summary>The tick of <see cref="Current"/> this physics tick is: 0 on the tick it started.</summary>
    public int MoveTick { get; private set; }

    /// <summary>Once per physics tick.</summary>
    /// <param name="pressed">The moves whose button went down on this tick; empty on most ticks.</param>
    /// <returns>The move that started on this tick (its first tick is this one), or null.</returns>
    public MoveData? Tick(params string[] pressed)
    {
        if (Current is not null && ++MoveTick >= Current.Length) Current = null;
        foreach (var (name, buffer) in _buffers) buffer.Tick(Array.IndexOf(pressed, name) >= 0);
        // In the order the move's windows list them, so a designer decides which wins when two are pressed together.
        IEnumerable<string> candidates = Current is null ? _moves.Keys : Current.Cancels.Select(c => c.Into);
        foreach (var name in candidates)
        {
            if (!_buffers.TryGetValue(name, out var buffer) || !buffer.TryConsume(CanStart(name))) continue;
            Current = _moves[name];
            MoveTick = 0;
            return Current;
        }
        return null;
    }

    /// <summary>True when <paramref name="name"/> could start on this tick.</summary>
    public bool CanStart(string name) =>
        Current is null || Current.Cancels.Any(c => c.Into == name && MoveTick >= c.From && MoveTick <= c.To);
}
