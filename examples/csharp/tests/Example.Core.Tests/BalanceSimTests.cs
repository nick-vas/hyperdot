using System.Text.Json.Nodes;
using Example.Core.Determinism;
using Example.Core.Economy;
using Xunit;

namespace Example.Core.Tests;

public sealed class BalanceSimTests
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

    static JsonObject Read(string file) => JsonNode.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, file)))!.AsObject();

    /// <summary>tests/Test-Balance.ps1 holds the GDScript twin to the same balance-report.json.</summary>
    [Fact]
    public void TheReportIsTheOneBothLanguagesGive()
    {
        var report = BalanceSim.Run(Read("balance-example.json"), new DuelRules());
        Assert.True(JsonNode.DeepEquals(Read("balance-report.json"), JsonNode.Parse(report.ToJsonString())), report.ToJsonString());
        Assert.Equal(report.ToJsonString(), BalanceSim.Run(Read("balance-example.json"), new DuelRules()).ToJsonString());
    }

    [Fact]
    public void ALimitAtTheTrueRateIsUnclearAndOneFarAwayFails()
    {
        string Verdict(string band)
        {
            var config = JsonNode.Parse("""{"games":500,"scenarios":[{"name":"a","bot":"careful","set":{"enemyHp":45,"enemyHit":8},"expect":{"winRate":BAND}}]}""".Replace("BAND", band))!.AsObject();
            return (string)BalanceSim.Run(config, new DuelRules())["scenarios"]![0]!["checks"]![1]!["verdict"]!;
        }
        Assert.Equal("unclear", Verdict("[0.74, null]"));
        Assert.Equal("inside", Verdict("[0.6, null]"));
        Assert.Equal("outside", Verdict("[0.9, null]"));
    }

    [Fact]
    public void AThirdChoiceWithFewGamesLeavesTheGapUnclear()
    {
        const string One = """{"name":"N","bot":"careful","group":"weapon","games":G,"set":{"enemyHp":45,"enemyHit":8}}""";
        var scenarios = new[] { 2000, 2000, 2 }.Select((games, i) => One.Replace("N", $"{i}").Replace("G", $"{games}"));
        var config = JsonNode.Parse("""{"groups":{"weapon":{"maxGap":0.3}},"scenarios":[ALL]}""".Replace("ALL", string.Join(",", scenarios)))!.AsObject();
        Assert.Equal("unclear", (string?)BalanceSim.Run(config, new DuelRules())["groups"]![0]!["checks"]![0]!["verdict"]);
    }

    const string Two = """{"scenarios":[{"name":"a","bot":"careful","group":"weapon"},{"name":"b","bot":"careful","group":"weapon"}]""";

    [Theory]
    [InlineData("""{"scenarios":[{"name":"a","bot":"careful","expect":{"winrate":[0,1]}}]}""", "a: expect 'winrate' is not winRate, unfinished or <metric>.mean, .p10, .median, .p90")]
    [InlineData("""{"scenarios":[{"name":"a","bot":"careful","games":0}]}""", "a: 'games' needs a whole number from 1")]
    [InlineData("""{"schema":"x/1","seed":1.5,"games":"9","maxTurns":0,"scenarios":[]}""", "'schema' is not hyperdot-balance/1; 'seed' needs a whole number; 'games' needs a whole number from 1; 'maxTurns' needs a whole number from 1; 'scenarios' needs at least one entry")]
    [InlineData("""{"scenarios":[7,{"name":"a","bot":"careful","set":[],"expect":{"winRate":[0.9,0.1],"turns.p10":[null,null],"turns.p90":["1",2]}}]}""", "each scenario needs to be an object; a: 'set' needs an object; a: expect 'winRate' needs [low, high], null for no limit; a: expect 'turns.p10' needs [low, high], null for no limit; a: expect 'turns.p90' needs [low, high], null for no limit")]
    [InlineData("""{"schema":5,"scenarios":[{"name":"a","bot":"careful","group":5,"expct":{}}]}""", "'schema' is not hyperdot-balance/1; a: unknown key 'expct'; a: 'group' needs a name")]
    [InlineData("""{"groups":{"weapon":3},"scenarios":[{"name":"a","bot":"careful"}]}""", "groups.weapon: needs an object")]
    [InlineData(Two + """, "groups":{"weapon":{"maxgap":0.1}}}""", "groups.weapon: unknown key 'maxgap'; groups.weapon: 'maxGap' needs a number")]
    [InlineData(Two + """, "groups":{"weapon":{}}}""", "groups.weapon: 'maxGap' needs a number")]
    [InlineData(Two + """, "groups":{"wepon":{"maxGap":0.1}}}""", "a: 'groups' has no 'weapon'; b: 'groups' has no 'weapon'; groups.wepon: a gap needs at least two scenarios with this group")]
    [InlineData(Two + """, "groups":{"weapon":{"maxGap":0.1},"armour":{"maxGap":0.1}}}""", "groups.armour: a gap needs at least two scenarios with this group")]
    [InlineData("""{"scenarioes":[]}""", "unknown key 'scenarioes'; 'scenarios' needs at least one entry")]
    public void AMistakeInTheFileIsNamed(string json, string message) =>
        Assert.Equal(message, (string?)BalanceSim.Run(JsonNode.Parse(json)!.AsObject(), new DuelRules())["error"]!["message"]);
}
