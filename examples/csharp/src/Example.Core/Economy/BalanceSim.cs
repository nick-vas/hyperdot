using System.Text.Json;
using System.Text.Json.Nodes;
using Example.Core.Determinism;

namespace Example.Core.Economy;

// Plays a game's rules many times with bots and says how often they win, how long it takes and whether that is inside the
// band the design asks for. The GDScript twin is ci/godot/templates/balance/balance_sim.gd: the same balance.json, the
// same seed and the same rules give the same report. The rules and the bots draw from a stream each, made from the seed
// and the game's number, so game 17 has the same luck before and after a change, and with another bot.

/// <summary>A game's rules as the simulation needs them: the same classes the game runs, not a second copy.</summary>
public interface IBalanceRules<TState, TAction>
{
    TState Start(JsonObject settings, ref DeterministicRandom luck);
    IReadOnlyList<TAction> Actions(TState state);
    void Act(TState state, TAction action, ref DeterministicRandom luck);
    /// <summary>Empty while the game goes on, then "win", "lose" or another word of the game's own.</summary>
    string Result(TState state);
    IEnumerable<(string Name, double Value)> Metrics(TState state);
    BalanceBot<TState, TAction> Bot(string name);
}

public delegate TAction BalanceBot<TState, TAction>(TState state, IReadOnlyList<TAction> actions, ref DeterministicRandom luck);

public static class BalanceSim
{
    public const string Schema = "hyperdot-balance/1";
    const double Z = 1.959964;   // 95%
    const long Most = 1L << 53;  // the largest whole number that a JSON number holds exactly in both languages
    static readonly string[] Shares = ["mean", "p10", "median", "p90"];

    /// <summary>Runs every scenario of a balance.json and returns its report (docs/balance.md).</summary>
    public static JsonObject Run<TState, TAction>(JsonObject config, IBalanceRules<TState, TAction> rules)
    {
        var problems = CheckConfig(config);
        if (problems.Count > 0)
            return new() { ["schema"] = Schema, ["ok"] = false, ["error"] = new JsonObject { ["code"] = "invalid-balance", ["message"] = string.Join("; ", problems) } };
        long seed = Count(config, "seed", 1);
        var scenarios = new JsonArray();
        foreach (var node in config["scenarios"]!.AsArray())
        {
            var s = node!.AsObject();
            scenarios.Add(Play(rules, s, unchecked((ulong)seed), Count(s, "games", Count(config, "games", 1000)), Count(config, "maxTurns", 500)));
        }
        var groups = Groups(config, scenarios);
        JsonArray failed = [], unclear = [];
        foreach (var item in scenarios.Concat(groups))
            foreach (var check in item!["checks"]!.AsArray())
                if ((string?)check!["verdict"] is var v && v != "inside")
                    (v == "outside" ? failed : unclear).Add($"{(string?)item["name"]}: {(string?)check["message"]}");
        return new() { ["schema"] = Schema, ["ok"] = failed.Count == 0, ["seed"] = seed, ["scenarios"] = scenarios, ["groups"] = groups, ["failed"] = failed, ["unclear"] = unclear };
    }

    public static JsonObject Play<TState, TAction>(IBalanceRules<TState, TAction> rules, JsonObject scenario, ulong seed, long games, long maxTurns)
    {
        var choose = rules.Bot((string)scenario["bot"]!);
        var settings = scenario["set"]?.AsObject() ?? [];
        var values = new Dictionary<string, List<double>> { ["turns"] = [] };
        var results = new Dictionary<string, int>();
        for (long game = 0; game < games; game++)
        {
            var luck = new DeterministicRandom(Mix(seed, (ulong)game * 2));
            var botLuck = new DeterministicRandom(Mix(seed, (ulong)game * 2 + 1));
            var state = rules.Start(settings, ref luck);
            long turns = 0;
            string result;
            while ((result = rules.Result(state)) == "" && turns++ < maxTurns)
                rules.Act(state, choose(state, rules.Actions(state), ref botLuck), ref luck);
            if (result == "") { result = "unfinished"; turns = maxTurns; }
            results[result] = results.GetValueOrDefault(result) + 1;
            values["turns"].Add(turns);
            foreach (var (name, value) in rules.Metrics(state))
            {
                if (name == "turns") continue;   // the simulation's own count
                if (!double.IsFinite(value)) throw new InvalidOperationException($"{(string?)scenario["name"]}: Metrics gave {value} for '{name}', not a finite number");
                if (!values.TryGetValue(name, out var list)) values[name] = list = [];
                list.Add(value);
            }
        }
        int wins = results.GetValueOrDefault("win");
        var (from, to) = Interval(wins, games);
        var stats = new JsonObject();
        foreach (var (name, list) in values) stats[name] = Stats(list);
        var report = new JsonObject
        {
            ["name"] = (string?)scenario["name"], ["bot"] = (string?)scenario["bot"], ["games"] = games,
            ["results"] = new JsonObject(results.Select(r => KeyValuePair.Create(r.Key, (JsonNode?)r.Value))),
            ["winRate"] = Round((double)wins / games), ["winRate95"] = new JsonArray(Round(from), Round(to)), ["stats"] = stats,
        };
        report["checks"] = Checks(scenario["expect"]?.AsObject() ?? [], report, from, to, (double)results.GetValueOrDefault("unfinished") / games);
        return report;
    }

    /// <summary>Wilson's 95% interval for a share: never outside 0 to 1, and honest near both ends.</summary>
    public static (double From, double To) Interval(int count, long total)
    {
        double p = (double)count / total, z2 = Z * Z / total, middle = (p + z2 / 2) / (1 + z2);
        double half = Z * Math.Sqrt(p * (1 - p) / total + z2 / (4 * total)) / (1 + z2);
        return (Math.Max(0, middle - half), Math.Min(1, middle + half));
    }

    /// <summary>A seed for game <paramref name="index"/> (splitmix64): seeds 1, 2, 3 straight into xorshift64* give first draws that look alike.</summary>
    public static ulong Mix(ulong seed, ulong index)
    {
        ulong z = seed + (index + 1) * 0x9E3779B97F4A7C15;
        z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
        z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
        return z ^ (z >> 31);
    }

    /// <summary>What is wrong with a balance.json, so a misspelled key never becomes a check that did not run.</summary>
    public static IReadOnlyList<string> CheckConfig(JsonObject config)
    {
        var problems = new List<string>();
        string[] top = ["schema", "rules", "seed", "games", "maxTurns", "scenarios", "groups"], inner = ["name", "bot", "set", "games", "group", "expect"];
        problems.AddRange(config.Select(p => p.Key).Except(top).Select(k => $"unknown key '{k}'"));
        if (config.ContainsKey("schema") && Word(config, "schema") != Schema) problems.Add($"'schema' is not {Schema}");
        if (!Whole(config, "seed", -Most)) problems.Add("'seed' needs a whole number");
        foreach (string key in (string[])["games", "maxTurns"])
            if (!Whole(config, key, 1)) problems.Add($"'{key}' needs a whole number from 1");
        if (config["scenarios"] is not JsonArray { Count: > 0 } list) return [.. problems, "'scenarios' needs at least one entry"];
        if (!IsObject(config, "groups")) return [.. problems, "'groups' needs an object"];
        var names = new HashSet<string>();
        var used = new Dictionary<string, int>();
        var groups = config["groups"]?.AsObject() ?? [];
        foreach (var node in list)
        {
            if (node is not JsonObject s) { problems.Add("each scenario needs to be an object"); continue; }
            string label = Word(s, "name");
            if (label == "" || !names.Add(label) || Word(s, "bot") == "") problems.Add($"each scenario needs a 'bot' and a 'name' of its own ('{label}')");
            if (!Whole(s, "games", 1)) problems.Add($"{label}: 'games' needs a whole number from 1");
            problems.AddRange(s.Select(p => p.Key).Except(inner).Select(k => $"{label}: unknown key '{k}'"));
            foreach (string key in (string[])["set", "expect"])
                if (!IsObject(s, key)) problems.Add($"{label}: '{key}' needs an object");
            foreach (var (key, band) in s["expect"] as JsonObject ?? [])
            {
                if (key is not ("winRate" or "unfinished") && !(key.Split('.') is [_, var share] && Shares.Contains(share)))
                    problems.Add($"{label}: expect '{key}' is not winRate, unfinished or <metric>.mean, .p10, .median, .p90");
                if (!IsBand(band)) problems.Add($"{label}: expect '{key}' needs [low, high], null for no limit");
            }
            if (!s.ContainsKey("group")) continue;
            string group = Word(s, "group");
            if (group == "") { problems.Add($"{label}: 'group' needs a name"); continue; }
            used[group] = used.GetValueOrDefault(group) + 1;
            if (!groups.ContainsKey(group)) problems.Add($"{label}: 'groups' has no '{group}'");
        }
        foreach (var (group, node) in groups)
        {
            if (node is not JsonObject rule) { problems.Add($"groups.{group}: needs an object"); continue; }
            problems.AddRange(rule.Select(p => p.Key).Where(k => k != "maxGap").Select(k => $"groups.{group}: unknown key '{k}'"));
            if (Number(rule["maxGap"]) is null) problems.Add($"groups.{group}: 'maxGap' needs a number");
            if (used.GetValueOrDefault(group) < 2) problems.Add($"groups.{group}: a gap needs at least two scenarios with this group");
        }
        return problems;
    }

    static string Word(JsonObject from, string key) => from[key] is JsonValue v && v.TryGetValue(out string? text) ? text : "";

    static bool IsObject(JsonObject from, string key) => !from.ContainsKey(key) || from[key] is JsonObject;

    static double? Number(JsonNode? node) =>
        node is JsonValue v && v.GetValueKind() == JsonValueKind.Number && double.Parse(v.ToJsonString(), System.Globalization.CultureInfo.InvariantCulture) is var n && double.IsFinite(n) ? n : null;

    static bool Whole(JsonObject from, string key, long least) =>
        !from.ContainsKey(key) || (Number(from[key]) is { } n && n >= least && n <= Most && n == Math.Floor(n));

    static long Count(JsonObject from, string key, long otherwise) => (long?)Number(from[key]) ?? otherwise;

    // Two limits, at least one of them a number, the lower one first.
    static bool IsBand(JsonNode? node)
    {
        if (node is not JsonArray { Count: 2 } band) return false;
        double? low = Number(band[0]), high = Number(band[1]);
        return (band[0] is null || low is not null) && (band[1] is null || high is not null) && (low ?? high) is not null && !(low > high);
    }

    static JsonArray Checks(JsonObject expect, JsonObject played, double from, double to, double unfinished)
    {
        var bands = new Dictionary<string, JsonNode?> { ["unfinished"] = new JsonArray(null, 0.0) };
        foreach (var (key, band) in expect) bands[key] = band;
        var checks = new JsonArray();
        foreach (var (key, band) in bands)
        {
            double low = Number(band![0]) ?? double.NegativeInfinity, high = Number(band[1]) ?? double.PositiveInfinity;
            if (key == "winRate") { checks.Add(Verdict(key, (double)played["winRate"]!, from, to, low, high)); continue; }
            string[] parts = key.Split('.');
            // Judged as it is: one game in 200,000 is not none.
            if (key == "unfinished") { checks.Add(Verdict(key, unfinished > 0 ? Math.Max(Round(unfinished), 0.0001) : 0, unfinished, unfinished, low, high)); continue; }
            double? value = (double?)played["stats"]![parts[0]]?[parts[1]];
            checks.Add(value is { } v ? Verdict(key, v, v, v, low, high)
                : new JsonObject { ["key"] = key, ["verdict"] = "outside", ["message"] = $"the rules' metrics have no '{parts[0]}'" });
        }
        return checks;
    }

    // inside or outside only when the whole interval is; a rate whose interval crosses a limit needs more games to tell.
    static JsonObject Verdict(string key, double value, double from, double to, double low, double high)
    {
        string verdict = from >= low && to <= high ? "inside" : to < low || from > high ? "outside" : "unclear";
        string band = double.IsInfinity(low) ? $"at most {Text(high)}" : double.IsInfinity(high) ? $"at least {Text(low)}" : $"{Text(low)} to {Text(high)}";
        string message = $"{key} is {Text(value)}, wanted {band}";
        if (verdict == "unclear") message += $" ({(key == "winRate" ? "95%:" : "could be")} {Text(Round(from))} to {Text(Round(to))}; play more games)";
        return new() { ["key"] = key, ["value"] = value, ["verdict"] = verdict, ["message"] = message };
    }

    static JsonArray Groups(JsonObject config, JsonArray played)
    {
        var groups = new JsonArray();
        var named = config["scenarios"]!.AsArray().Select((s, i) => (Group: (string?)s!["group"], Played: played[i]!)).Where(p => !string.IsNullOrEmpty(p.Group));
        foreach (var members in named.GroupBy(p => p.Group, p => p.Played))
        {
            var best = members.MaxBy(m => (double)m["winRate"]!)!;
            var worst = members.MinBy(m => (double)m["winRate"]!)!;
            double gap = Round((double)best["winRate"]! - (double)worst["winRate"]!);
            // Every member counts: one with few games may be the best or the worst after all.
            var lows = members.Select(m => (double)m["winRate95"]![0]!).ToList();
            var highs = members.Select(m => (double)m["winRate95"]![1]!).ToList();
            double from = Math.Max(0, lows.Max() - highs.Min()), to = highs.Max() - lows.Min();
            double limit = Number(config["groups"]![members.Key!]!["maxGap"])!.Value;
            groups.Add(new JsonObject
            {
                ["name"] = members.Key, ["best"] = (string?)best["name"], ["worst"] = (string?)worst["name"], ["gap"] = gap,
                ["checks"] = new JsonArray(Verdict("gap", gap, from, to, double.NegativeInfinity, limit)),
            });
        }
        return groups;
    }

    static JsonObject Stats(List<double> values)
    {
        var sorted = values.Order().ToList();
        double At(double share) => Round(sorted[(int)(share * (sorted.Count - 1))]);
        return new() { ["n"] = values.Count, ["mean"] = Round(values.Sum() / values.Count), ["p10"] = At(0.1), ["median"] = At(0.5), ["p90"] = At(0.9) };
    }

    static double Round(double value) => Math.Floor(value * 10000 + 0.5) / 10000;

    // Numbers as GDScript writes them ("5.0"), in every culture, so both reports read the same.
    static string Text(double value) => value.ToString("0.0##############", System.Globalization.CultureInfo.InvariantCulture);
}
