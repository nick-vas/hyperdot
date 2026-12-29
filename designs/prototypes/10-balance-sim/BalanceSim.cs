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
    static readonly string[] Shares = ["mean", "p10", "median", "p90"];

    /// <summary>Runs every scenario of a balance.json and returns its report (docs/json.md, "The balance report").</summary>
    public static JsonObject Run<TState, TAction>(JsonObject config, IBalanceRules<TState, TAction> rules)
    {
        var problems = CheckConfig(config);
        if (problems.Count > 0)
            return new() { ["schema"] = Schema, ["ok"] = false, ["error"] = new JsonObject { ["code"] = "invalid-balance", ["message"] = string.Join("; ", problems) } };
        long seed = (long?)config["seed"] ?? 1;
        var scenarios = new JsonArray();
        foreach (var node in config["scenarios"]!.AsArray())
        {
            var s = node!.AsObject();
            scenarios.Add(Play(rules, s, (ulong)seed, (int?)s["games"] ?? (int?)config["games"] ?? 1000, (int?)config["maxTurns"] ?? 500));
        }
        var groups = Groups(config, scenarios);
        JsonArray failed = [], unclear = [];
        foreach (var item in scenarios.Concat(groups))
            foreach (var check in item!["checks"]!.AsArray())
                if ((string?)check!["verdict"] is var v && v != "inside")
                    (v == "outside" ? failed : unclear).Add($"{(string?)item["name"]}: {(string?)check["message"]}");
        return new() { ["schema"] = Schema, ["ok"] = failed.Count == 0, ["seed"] = seed, ["scenarios"] = scenarios, ["groups"] = groups, ["failed"] = failed, ["unclear"] = unclear };
    }

    public static JsonObject Play<TState, TAction>(IBalanceRules<TState, TAction> rules, JsonObject scenario, ulong seed, int games, int maxTurns)
    {
        var choose = rules.Bot((string)scenario["bot"]!);
        var settings = scenario["set"]?.AsObject() ?? [];
        var values = new Dictionary<string, List<double>> { ["turns"] = [] };
        var results = new Dictionary<string, int>();
        for (int game = 0; game < games; game++)
        {
            var luck = new DeterministicRandom(Mix(seed, (ulong)game * 2));
            var botLuck = new DeterministicRandom(Mix(seed, (ulong)game * 2 + 1));
            var state = rules.Start(settings, ref luck);
            int turns = 0;
            string result;
            while ((result = rules.Result(state)) == "" && turns++ < maxTurns)
                rules.Act(state, choose(state, rules.Actions(state), ref botLuck), ref luck);
            if (result == "") { result = "unfinished"; turns = maxTurns; }
            results[result] = results.GetValueOrDefault(result) + 1;
            values["turns"].Add(turns);
            foreach (var (name, value) in rules.Metrics(state))
            {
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
    public static (double From, double To) Interval(int count, int total)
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

    public static IReadOnlyList<string> CheckConfig(JsonObject config)
    {
        var problems = new List<string>();
        string[] top = ["schema", "rules", "seed", "games", "maxTurns", "scenarios", "groups"], inner = ["name", "bot", "set", "games", "group", "expect"];
        problems.AddRange(config.Select(p => p.Key).Except(top).Select(k => $"unknown key '{k}'"));
        if (config["scenarios"] is not JsonArray { Count: > 0 } list) return [.. problems, "'scenarios' needs at least one entry"];
        var names = new HashSet<string>();
        var used = new Dictionary<string, int>();
        var groups = config["groups"]?.AsObject() ?? [];
        foreach (var s in list.Select(n => n!.AsObject()))
        {
            string label = (string?)s["name"] ?? "";
            if (label == "" || !names.Add(label) || !s.ContainsKey("bot")) problems.Add($"each scenario needs a 'bot' and a 'name' of its own ('{label}')");
            if (((int?)s["games"] ?? (int?)config["games"] ?? 1000) < 1) problems.Add($"{label}: games must be at least 1");
            problems.AddRange(s.Select(p => p.Key).Except(inner).Select(k => $"{label}: unknown key '{k}'"));
            foreach (var (key, band) in s["expect"]?.AsObject() ?? [])
            {
                if (key is not ("winRate" or "unfinished") && !(key.Split('.') is [_, var share] && Shares.Contains(share)))
                    problems.Add($"{label}: expect '{key}' is not winRate, unfinished or <metric>.mean, .p10, .median, .p90");
                if (band is not JsonArray { Count: 2 }) problems.Add($"{label}: expect '{key}' needs [low, high], null for no limit");
            }
            string group = (string?)s["group"] ?? "";
            used[group] = used.GetValueOrDefault(group) + 1;
            if (group != "" && !groups.ContainsKey(group)) problems.Add($"{label}: 'groups' has no '{group}'");
        }
        foreach (var (group, node) in groups)
        {
            var rule = node!.AsObject();
            problems.AddRange(rule.Select(p => p.Key).Where(k => k != "maxGap").Select(k => $"groups.{group}: unknown key '{k}'"));
            if (rule["maxGap"]?.GetValueKind() != JsonValueKind.Number) problems.Add($"groups.{group}: 'maxGap' needs a number");
            if (used.GetValueOrDefault(group) < 2) problems.Add($"groups.{group}: a gap needs at least two scenarios with this group");
        }
        return problems;
    }

    static JsonArray Checks(JsonObject expect, JsonObject played, double from, double to, double unfinished)
    {
        var bands = new Dictionary<string, JsonNode?> { ["unfinished"] = new JsonArray(null, 0.0) };
        foreach (var (key, band) in expect) bands[key] = band;
        var checks = new JsonArray();
        foreach (var (key, band) in bands)
        {
            double low = (double?)band![0] ?? double.NegativeInfinity, high = (double?)band[1] ?? double.PositiveInfinity;
            if (key == "winRate") { checks.Add(Verdict(key, (double)played["winRate"]!, from, to, low, high)); continue; }
            string[] parts = key.Split('.');
            double? value = key == "unfinished" ? Round(unfinished) : (double?)played["stats"]![parts[0]]?[parts[1]];
            checks.Add(value is { } v ? Verdict(key, v, v, v, low, high)
                : new JsonObject { ["key"] = key, ["verdict"] = "outside", ["message"] = $"the rules' Metrics() has no '{parts[0]}'" });
        }
        return checks;
    }

    // inside or outside only when the whole interval is; a rate whose interval crosses a limit needs more games to tell.
    static JsonObject Verdict(string key, double value, double from, double to, double low, double high)
    {
        string verdict = from >= low && to <= high ? "inside" : to < low || from > high ? "outside" : "unclear";
        string band = double.IsInfinity(low) ? $"at most {Text(high)}" : double.IsInfinity(high) ? $"at least {Text(low)}" : $"{Text(low)} to {Text(high)}";
        string message = $"{key} is {Text(value)}, wanted {band}";
        if (verdict == "unclear") message += $" (95%: {Text(Round(from))} to {Text(Round(to))}; play more games)";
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
            double from = Math.Max(0, (double)best["winRate95"]![0]! - (double)worst["winRate95"]![1]!), to = (double)best["winRate95"]![1]! - (double)worst["winRate95"]![0]!;
            double limit = (double)config["groups"]![members.Key!]!["maxGap"]!;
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
        return new() { ["mean"] = Round(values.Sum() / values.Count), ["p10"] = At(0.1), ["median"] = At(0.5), ["p90"] = At(0.9) };
    }

    static double Round(double value) => Math.Floor(value * 10000 + 0.5) / 10000;

    // Numbers as GDScript writes them ("5.0"), in every culture, so both reports read the same.
    static string Text(double value) => value.ToString("0.0###", System.Globalization.CultureInfo.InvariantCulture);
}
