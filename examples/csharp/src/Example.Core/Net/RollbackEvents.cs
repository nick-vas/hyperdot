namespace Example.Core.Net;

public enum RollbackEventKind
{
    /// <summary>It happened as far as this machine can tell; the other player's input may still undo it.</summary>
    Predicted,
    /// <summary>A predicted event did not happen after all: fade its effect out, take the number back.</summary>
    Undone,
    /// <summary>It happened, on both machines, for good.</summary>
    Confirmed,
}

/// <param name="WasPredicted">
/// For a confirmed event: whether it was reported as predicted before (and not undone since). An event nobody predicted
/// arrives confirmed only, so an effect played on prediction alone is sometimes missed: play it here when this is false.
/// </param>
public readonly record struct RollbackEvent<TEvent>(int Frame, TEvent Event, RollbackEventKind Kind, bool WasPredicted);

/// <summary>What a <see cref="RollbackSession{TState,TInput}"/> tells its event queue: which frame it steps, and what is final.</summary>
public interface IRollbackEvents
{
    /// <summary>Before each step of a frame, the first and every re-simulation.</summary>
    void BeginFrame(int frame);
    /// <summary>After a tick: frames up to and including <paramref name="confirmedFrame"/> will not change again.</summary>
    void EndTick(int confirmedFrame);
}

/// <summary>
/// Events out of a simulation that steps its frames more than once. The simulation calls <see cref="Raise"/> whenever a
/// thing happens, in every step, and never plays anything itself. The queue compares what each run of a frame raised and
/// reports an event once when it is predicted, once when it is confirmed, and when a predicted one was undone.
/// Give the same queue to the simulation and to the session, and after each Advance handle what <see cref="Drain"/> returns:
/// <code>
/// foreach (var e in events.Drain())
///     if (e.Kind == RollbackEventKind.Predicted || (e.Kind == RollbackEventKind.Confirmed &amp;&amp; !e.WasPredicted)) Spark(e);
///     else if (e.Kind == RollbackEventKind.Undone) FadeOut(e);
/// </code>
/// Anything that cannot be taken back ("you won", an achievement, a save) waits for Confirmed. An event is its frame and
/// its value: a hit that a correction moves to the next frame, or gives other damage, is one undone and one new, reported
/// in the same tick with the undone first, so the game can move the effect it has instead of starting another.
/// </summary>
public sealed class RollbackEvents<TEvent> : IRollbackEvents where TEvent : IEquatable<TEvent>
{
    readonly SortedDictionary<int, List<TEvent>> _reported = new();   // frame: predicted events the game was told of
    readonly SortedDictionary<int, List<TEvent>> _raised = new();     // frame: what its last run this tick raised
    readonly List<RollbackEvent<TEvent>> _notices = new();
    int _final = -1;
    List<TEvent>? _current;

    /// <summary>
    /// Called by the simulation inside Step. Ignored outside a session's step (an offline replay, a SyncTest), and in a frame
    /// that is final already, which <see cref="SavePolicy.ConfirmedFrame"/> steps again.
    /// </summary>
    public void Raise(TEvent e) => _current?.Add(e);

    public void BeginFrame(int frame) => _current = frame <= _final ? null : _raised[frame] = new List<TEvent>();

    public void EndTick(int confirmedFrame)
    {
        _current = null;
        var added = new List<(int Frame, TEvent Event)>();
        foreach (var (frame, raised) in _raised)
        {
            var before = _reported.GetValueOrDefault(frame) ?? new List<TEvent>();
            var left = new List<TEvent>(before);   // matched one by one: two equal events in a frame are two events
            foreach (var e in raised) if (!left.Remove(e)) added.Add((frame, e));
            foreach (var e in left) { before.Remove(e); _notices.Add(new(frame, e, RollbackEventKind.Undone, false)); }
            _reported[frame] = before;
        }
        // Final first, then guesses: in frame order, since a confirmed frame is older than any predicted one.
        foreach (int frame in _raised.Keys.Concat(_reported.Keys).Where(f => f <= confirmedFrame).Distinct().Order().ToList())
        {
            foreach (var e in _reported.GetValueOrDefault(frame) ?? new List<TEvent>()) _notices.Add(new(frame, e, RollbackEventKind.Confirmed, true));
            foreach (var (_, e) in added.Where(a => a.Frame == frame)) _notices.Add(new(frame, e, RollbackEventKind.Confirmed, false));
            _reported.Remove(frame);
        }
        foreach (var (frame, e) in added.Where(a => a.Frame > confirmedFrame))
        {
            _reported[frame].Add(e);
            _notices.Add(new(frame, e, RollbackEventKind.Predicted, false));
        }
        _raised.Clear();
        _final = Math.Max(_final, confirmedFrame);
    }

    /// <summary>Everything reported since the last call, in order.</summary>
    public IReadOnlyList<RollbackEvent<TEvent>> Drain()
    {
        var notices = _notices.ToArray();
        _notices.Clear();
        return notices;
    }
}
