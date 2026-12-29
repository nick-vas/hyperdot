namespace Example.Core.Determinism;

/// <summary>
/// A simulation the kit can check: it steps by whole ticks from inputs alone, can copy its state out and back, and
/// can hash that state. Everything that affects the next tick (positions, the random generator's state, timers) belongs
/// in the state; nothing may come from the clock, a static or the order of a hash table.
/// </summary>
public interface IDeterministic<TState, TInput>
{
    TState Save();
    void Load(TState state);
    void Step(TInput input);
    ulong Checksum();
}

/// <summary>A run recorded as its inputs plus a checksum every few ticks: enough to replay it and to find where a replay drifts.</summary>
public sealed record Replay<TInput>(IReadOnlyList<TInput> Inputs, IReadOnlyDictionary<int, ulong> Checksums, int Interval);

public sealed record Divergence(int Tick, ulong Expected, ulong Actual)
{
    /// <summary>
    /// The values that differ, as "name: first, then again", when <see cref="DeterminismCheck.SyncTest{TState,TInput}"/> was given
    /// a way to name them; empty otherwise.
    /// </summary>
    public IReadOnlyList<string> Fields { get; init; } = Array.Empty<string>();
}

public static class DeterminismCheck
{
    /// <summary>Runs the inputs from the simulation's current state, keeping a checksum every <paramref name="interval"/> ticks.</summary>
    public static Replay<TInput> Record<TState, TInput>(IDeterministic<TState, TInput> sim, IReadOnlyList<TInput> inputs, int interval = 60)
    {
        var sums = new Dictionary<int, ulong> { [0] = sim.Checksum() };
        for (int t = 0; t < inputs.Count; t++)
        {
            sim.Step(inputs[t]);
            if ((t + 1) % interval == 0 || t + 1 == inputs.Count) sums[t + 1] = sim.Checksum();
        }
        return new Replay<TInput>(inputs, sums, interval);
    }

    /// <summary>Plays a replay on a fresh simulation; the first checkpoint that differs, or null when it matches throughout.</summary>
    public static Divergence? Verify<TState, TInput>(IDeterministic<TState, TInput> sim, Replay<TInput> replay)
    {
        if (replay.Checksums.TryGetValue(0, out ulong start) && sim.Checksum() != start) return new Divergence(0, start, sim.Checksum());
        for (int t = 0; t < replay.Inputs.Count; t++)
        {
            sim.Step(replay.Inputs[t]);
            if (replay.Checksums.TryGetValue(t + 1, out ulong expected) && sim.Checksum() != expected)
                return new Divergence(t + 1, expected, sim.Checksum());
        }
        return null;
    }

    /// <summary>
    /// GGPO's SyncTest: every tick, step, then load the state from <paramref name="depth"/> ticks back, step those
    /// ticks again and compare each checksum with the first run. A difference means state that Save misses (a static,
    /// a cached value, the random generator) or a step that depends on more than its input. Rollback netcode replays
    /// ticks exactly like this, so a game that fails here desyncs online.
    /// Depth 1 (GGPO's default) misses state that goes stale over several ticks, such as a value refreshed every few
    /// ticks into a field Save leaves out; test at the session's rollback window (NetherRealm ran 7 every frame).
    /// <paramref name="describe"/> turns a state into named values, so the divergence says which differ
    /// (<see cref="Divergence.Fields"/>). It is called only after a mismatch, on the two states; passing it costs one more
    /// Save a tick, to have the first run's state at hand.
    /// </summary>
    public static Divergence? SyncTest<TState, TInput>(IDeterministic<TState, TInput> sim, IReadOnlyList<TInput> inputs, int depth = 1,
        Func<TState, IEnumerable<(string Name, object? Value)>>? describe = null)
    {
        ArgumentOutOfRangeException.ThrowIfLessThan(depth, 1);
        var saved = new TState[depth];          // the state before tick t, at t % depth
        var sums = new ulong[depth];            // the checksum after tick t, at t % depth
        for (int t = 0; t < inputs.Count; t++)
        {
            saved[t % depth] = sim.Save();
            sim.Step(inputs[t]);
            sums[t % depth] = sim.Checksum();
            var newest = describe == null ? default : sim.Save();
            int from = Math.Max(0, t + 1 - depth);
            sim.Load(saved[from % depth]);
            for (int k = from; k <= t; k++)
            {
                sim.Step(inputs[k]);
                ulong again = sim.Checksum();
                if (again == sums[k % depth]) continue;
                var divergence = new Divergence(k + 1, sums[k % depth], again);
                // The first run's state after tick k is the one saved before tick k + 1, or the newest.
                return describe == null ? divergence
                    : divergence with { Fields = Differences(describe(k == t ? newest! : saved[(k + 1) % depth]), describe(sim.Save())) };
            }
        }
        return null;
    }

    /// <summary>
    /// What a rollback does that <see cref="SyncTest"/> does not: it steps ticks with wrong inputs, loads, steps the real ones and compares
    /// each checksum with a simulation that never guessed. SyncTest steps the same inputs again, so a table filled on the wrong guess and
    /// kept across Load looks right to it.
    /// The guess is 1, 2, ... <paramref name="depth"/> ticks long in turn (at one fixed length a cache of the last tick was never caught) and
    /// comes from half a recording further on: holding the last input, as netcode does, hides a bug that remembers the previous button.
    /// With one or two ticks, or the same input throughout, that guess is the real input and nothing is tested. A static field is shared
    /// by both simulations, so what a wrong guess leaves in one is not seen.
    /// </summary>
    public static Divergence? RollbackTest<TState, TInput>(Func<IDeterministic<TState, TInput>> create, IReadOnlyList<TInput> inputs, int depth = 7)
    {
        ArgumentOutOfRangeException.ThrowIfLessThan(depth, 1);
        IDeterministic<TState, TInput> straight = create(), rolled = create();
        if (ReferenceEquals(straight, rolled)) throw new ArgumentException("create must make a new simulation each time: one compared with itself always agrees", nameof(create));
        for (int from = 0, round = 0, to; from < inputs.Count; from = to, round++)
        {
            to = Math.Min(inputs.Count, from + 1 + round % depth);
            TState saved = rolled.Save();
            for (int k = from; k < to; k++) rolled.Step(inputs[(k + inputs.Count / 2 + 1) % inputs.Count]);
            rolled.Load(saved);
            for (int k = from; k < to; k++)
            {
                straight.Step(inputs[k]);
                rolled.Step(inputs[k]);
                ulong expected = straight.Checksum(), actual = rolled.Checksum();
                if (actual != expected) return new Divergence(k + 1, expected, actual);
            }
        }
        return null;
    }

    /// <summary>
    /// A short list of inputs that still fails, not the shortest: takes out halves, quarters and so on down to single ticks. A bug that
    /// depends on the clock or a global generator does not fail every time, so run the result a few times before you trust it.
    /// </summary>
    public static IReadOnlyList<TInput> Reduce<TInput>(IReadOnlyList<TInput> inputs, Func<IReadOnlyList<TInput>, bool> fails)
    {
        var kept = inputs.ToList();
        for (int cut = kept.Count / 2; cut >= 1; cut /= 2)
            for (int at = 0; at + cut <= kept.Count;)
            {
                var shorter = new List<TInput>(kept);
                shorter.RemoveRange(at, cut);
                if (fails(shorter)) kept = shorter; else at += cut;
            }
        return kept;
    }

    static IReadOnlyList<string> Differences(IEnumerable<(string Name, object? Value)> first, IEnumerable<(string Name, object? Value)> again)
    {
        // As text: a float's shortest round-trip form, so two values that differ in one bit read differently (and -0 from 0).
        static string Text(object? value) => value == null ? "<null>" : Convert.ToString(value, System.Globalization.CultureInfo.InvariantCulture) ?? "";
        // A list's own text is its type's name: give its length and name its items instead.
        static List<(string Name, string Text)> Flat(string name, object? value)
        {
            if (value is not System.Collections.IEnumerable items || value is string) return [(name, Text(value))];
            var parts = new List<(string Name, string Text)>();
            int count = 0;
            foreach (object? item in items) parts.AddRange(Flat($"{name}[{count++}]", item));   // read now: an iterator may reuse its item
            parts.Insert(0, ($"{name}.Count", Text(count)));
            return parts;
        }
        // Matched by name, so a list that grows does not hide what is described after it. A name used twice: the first with
        // the first, the second with the second, their items too.
        static List<((string Described, int Nth, string Name) Key, string Text)> Named(IEnumerable<(string Name, object? Value)> values)
        {
            var seen = new Dictionary<string, int>();
            return values.SelectMany(v =>
            {
                int nth = seen[v.Name] = seen.GetValueOrDefault(v.Name) + 1;
                return Flat(v.Name, v.Value).Select(part => ((v.Name, nth, part.Name), part.Text));
            }).ToList();
        }
        var before = Named(first);
        var after = Named(again);
        var later = after.ToDictionary(v => v.Key, v => v.Text);
        var lines = new List<string>();
        foreach (var (key, text) in before)
        {
            if (!later.Remove(key, out string? then)) lines.Add($"{key.Name}: {text}, then missing");
            else if (then != text) lines.Add($"{key.Name}: {text}, then {then}");
        }
        foreach (var (key, text) in after.Where(v => later.ContainsKey(v.Key))) lines.Add($"{key.Name}: missing, then {text}");
        // The same values: a loop over a dictionary whose order follows its history, say.
        int moved = lines.Count > 0 ? -1 : before.Zip(after).ToList().FindIndex(pair => pair.First.Key != pair.Second.Key);
        if (moved >= 0) lines.Add($"the same values in another order: {before[moved].Key.Name}, then {after[moved].Key.Name}");
        if (lines.Count == 0) lines.Add("no named value differs: the names or Save() leave out something Checksum() covers, or a value's text does not show its contents");
        return lines;
    }

    /// <summary>FNV-1a over raw bytes: stable across runs and machines, unlike <see cref="HashCode"/>, which is seeded per process.</summary>
    public static ulong Fnv1a(ReadOnlySpan<byte> bytes, ulong hash = 14695981039346656037)
    {
        foreach (byte b in bytes) hash = (hash ^ b) * 1099511628211;
        return hash;
    }

    public static ulong Fnv1a(ulong hash, long value)
    {
        Span<byte> buffer = stackalloc byte[8];
        BitConverter.TryWriteBytes(buffer, value);
        return Fnv1a(buffer, hash);
    }
}

/// <summary>
/// A random generator whose whole state is one number, so it can be saved with the game and gives the same sequence on
/// every machine and .NET version (xorshift64*). System.Random's state cannot be saved, and its algorithm for a given
/// seed is not part of .NET's documented contract.
/// </summary>
public struct DeterministicRandom(ulong seed)
{
    public ulong State = seed == 0 ? 0x9E3779B97F4A7C15 : seed;

    public ulong NextULong()
    {
        State ^= State >> 12;
        State ^= State << 25;
        State ^= State >> 27;
        return State * 2685821657736338717UL;
    }

    /// <summary>0 &lt;= value &lt; <paramref name="max"/>, from integers only. Always one draw, even when max is 1: a
    /// shortcut that skips it puts one machine a draw behind the others.</summary>
    public int Next(int max) => (int)(NextULong() % (ulong)max);

    /// <summary>0 &lt;= value &lt; 1, from the top 53 bits of one draw: the same double on every machine.</summary>
    public double NextDouble() => (NextULong() >> 11) * (1.0 / (1UL << 53));
}
