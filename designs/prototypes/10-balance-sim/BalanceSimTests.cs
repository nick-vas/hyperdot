using System.Diagnostics;
using System.Text.Json.Nodes;
using Example.Core.Determinism;
using Example.Core.Economy;
using Xunit;
using Xunit.Abstractions;

namespace Example.Core.Tests;

public sealed class BalanceSimTests(ITestOutputHelper output)
{
    sealed class Duel { public int Hp, MaxHp, Enemy, Hit, Potions = 2; public (int Low, int High, double Chance) Weapon; }

    sealed class DuelRules : IBalanceRules<Duel, string>
    {
        static readonly Dictionary<string, (int, int, double)> Weapons = new() { ["sword"] = (4, 7, 0.9), ["axe"] = (7, 13, 0.55), ["dagger"] = (3, 5, 1.0) };
        static readonly string[] With = ["attack", "guard", "potion"], Without = ["attack", "guard"];
        static int Between(ref DeterministicRandom luck, int low, int high) => low + luck.Next(high - low + 1);

        public Duel Start(JsonObject set, ref DeterministicRandom luck) => new()
        {
            Hp = (int?)set["hp"] ?? 30, MaxHp = (int?)set["hp"] ?? 30, Enemy = (int?)set["enemyHp"] ?? 30, Hit = (int?)set["enemyHit"] ?? 6,
            Weapon = Weapons[(string?)set["weapon"] ?? "sword"],
        };
        public IReadOnlyList<string> Actions(Duel s) => s.Potions > 0 ? With : Without;
        public void Act(Duel s, string action, ref DeterministicRandom luck)
        {
            if (action == "attack" && luck.NextDouble() < s.Weapon.Chance) s.Enemy -= Between(ref luck, s.Weapon.Low, s.Weapon.High);
            if (action == "potion") { s.Potions--; s.Hp = Math.Min(s.MaxHp, s.Hp + 12); }
            if (s.Enemy <= 0) return;
            int hit = Between(ref luck, 1, s.Hit);
            s.Hp -= action == "guard" ? hit / 2 : hit;
        }
        public string Result(Duel s) => s.Enemy <= 0 ? "win" : s.Hp <= 0 ? "lose" : "";
        public IEnumerable<(string, double)> Metrics(Duel s) => [("hpLeft", Math.Max(0, s.Hp)), ("potionsLeft", s.Potions)];
        public BalanceBot<Duel, string> Bot(string name) => name switch
        {
            "random" => (Duel s, IReadOnlyList<string> a, ref DeterministicRandom luck) => a[luck.Next(a.Count)],
            "careful" => (Duel s, IReadOnlyList<string> a, ref DeterministicRandom _) => s.Hp <= 10 && a.Contains("potion") ? "potion" : "attack",
            _ => throw new ArgumentException($"no bot '{name}'"),
        };
    }

    static JsonObject Config() => JsonNode.Parse(File.ReadAllText(Environment.GetEnvironmentVariable("BAL_CFG")!))!.AsObject();

    [Fact]
    public void TheSameSeedGivesTheGDScriptTwinsReport()
    {
        var clock = Stopwatch.StartNew();
        var report = BalanceSim.Run(Config(), new DuelRules());
        output.WriteLine($"{clock.ElapsedMilliseconds} ms");
        File.WriteAllText(Environment.GetEnvironmentVariable("BAL_OUT")!, report.ToJsonString());
        Assert.Equal(report.ToJsonString(), BalanceSim.Run(Config(), new DuelRules()).ToJsonString());
    }

    const string Two = """{"scenarios":[{"name":"a","bot":"careful","group":"weapon"},{"name":"b","bot":"careful","group":"weapon"}]""";

    [Theory]
    [InlineData("""{"scenarios":[{"name":"a","bot":"careful","expect":{"winrate":[0,1]}}]}""", "a: expect 'winrate' is not winRate, unfinished or <metric>.mean, .p10, .median, .p90")]
    [InlineData("""{"scenarios":[{"name":"a","bot":"careful","games":0}]}""", "a: games must be at least 1")]
    [InlineData(Two + """, "groups":{"weapon":{"maxgap":0.1}}}""", "groups.weapon: unknown key 'maxgap'; groups.weapon: 'maxGap' needs a number")]
    [InlineData(Two + """, "groups":{"weapon":{}}}""", "groups.weapon: 'maxGap' needs a number")]
    [InlineData(Two + """, "groups":{"wepon":{"maxGap":0.1}}}""", "a: 'groups' has no 'weapon'; b: 'groups' has no 'weapon'; groups.wepon: a gap needs at least two scenarios with this group")]
    [InlineData(Two + """, "groups":{"weapon":{"maxGap":0.1},"armour":{"maxGap":0.1}}}""", "groups.armour: a gap needs at least two scenarios with this group")]
    [InlineData("""{"scenarioes":[]}""", "unknown key 'scenarioes'; 'scenarios' needs at least one entry")]
    public void AMistakeInTheFileIsNamed(string json, string message) =>
        Assert.Equal(message, (string?)BalanceSim.Run(JsonNode.Parse(json)!.AsObject(), new DuelRules())["error"]!["message"]);
}
