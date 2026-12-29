using Example.Core.Platform;
using GodotXbox;
using GodotXbox.Types;

namespace Example;

/// <summary>
/// Xbox on PC behind the kit's <see cref="IPlatformServices"/>. The local file stays the record the game reads; Xbox gets a
/// copy of each unlock and stat once a player is signed in. Without the extension, the title or a signed-in player the game
/// plays on with the local file.
/// </summary>
public sealed class XboxPlatform(IPlatformServices local, PlatformCatalog catalog, IReadOnlyDictionary<string, string> achievementIds, Action<string> log) : IPlatformServices
{
    XboxUser? _user;

    /// <summary>Call once at start-up. False, with one line in the log, when Xbox cannot be used.</summary>
    public async Task<bool> SignInAsync()
    {
        if (!Xbox.IsAvailable) { log("Xbox not used (the godot_gdk extension is not loaded)"); return false; }
        if (!Xbox.IsInitialized && Xbox.Initialize() is { Ok: false } init) { log($"Xbox not used ({init.Message})"); return false; }
        var signedIn = await Xbox.Users.AddDefaultUserAsync();
        _user = signedIn.Ok ? signedIn.DataAs<XboxUser>() : null;
        if (_user is null) { log($"Xbox not used (sign-in: {signedIn.Message})"); return false; }
        foreach (string id in catalog.Achievements.Where(local.IsAchievementUnlocked)) Send(id);     // earned while signed out
        foreach (string id in catalog.Stats) Xbox.Stats.SetStatInteger(_user, id, local.GetStat(id));
        return true;
    }

    public bool UnlockAchievement(string id)
    {
        if (!local.UnlockAchievement(id)) return false;
        Send(id);
        return true;
    }

    public void SetStat(string id, int value)
    {
        local.SetStat(id, value);
        if (_user != null) Xbox.Stats.SetStatInteger(_user, id, value);
    }

    public void StoreStats()
    {
        local.StoreStats();
        if (_user != null) _ = Report("stats", Xbox.Stats.FlushStatsAsync(_user));
    }

    public bool IsAchievementUnlocked(string id) => local.IsAchievementUnlocked(id);
    public int GetStat(string id) => local.GetStat(id);
    public bool SubmitScore(string leaderboard, int score, ScoreMethod method) => local.SubmitScore(leaderboard, score, method);
    public int? GetScore(string leaderboard) => local.GetScore(leaderboard);
    public void SetRichPresence(string key, string? value) => local.SetRichPresence(key, value);
    public IReadOnlyDictionary<string, string> RichPresence => local.RichPresence;

    void Send(string id)
    {
        if (_user != null) _ = Report(id, Xbox.Achievements.UpdateAchievementAsync(_user, achievementIds[id], 100));
    }

    async Task Report(string what, Task<XboxResult> call)
    {
        var result = await call;
        if (!result.Ok) log($"Xbox refused {what}: {result.Message} ({result.Code})");
    }
}
