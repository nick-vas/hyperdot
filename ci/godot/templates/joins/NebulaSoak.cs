using System;
using System.Collections.Generic;
using System.Linq;
using Godot;
using Nebula;
using Nebula.Utility.Tools;

/// <summary>
/// Joins Nebula to the kit's `soak`, as the main scene's root or a child of it. soak's flags come after `--`, where Nebula does not
/// look, so they are read here. Override Report to print the game's own metrics and failures. Without --soak-role it does nothing.
/// </summary>
public partial class NebulaSoak : Node
{
    const double ReportSeconds = 5;
    double _next = ReportSeconds, _age;

    public string Role { get; private set; } = "";
    /// <summary>The server has an open port and a world, or the client is connected.</summary>
    public bool Ready { get; private set; }

    public override async void _Ready()
    {
        var args = new Dictionary<string, string>();
        foreach (string[] pair in OS.GetCmdlineUserArgs().Select(a => a.Split('=', 2)))
            if (pair.Length == 2) args[pair[0]] = pair[1];       // the last one counts, as in the kit's own bot
        Role = args.GetValueOrDefault("--soak-role", "");
        if (Role == "") return;
        try
        {
            NetRunner.Instance.OverridePort(int.Parse(args["--soak-port"]));
            if (Role == "server")
            {
                Env.Instance.StartArgs["server"] = "";       // Nebula reads its role from here
                NetRunner.Instance.StartServer();            // only logs a failure
                if (!NetRunner.Instance.NetStarted) { Fail("the server could not open its port (Nebula needs IPv6 support)"); return; }
                await NetRunner.Instance.CreateWorld(new UUID(), GD.Load<PackedScene>(Env.Instance.InitialWorldScene));
                SetReady();
            }
            else
            {
                NetRunner.Instance.OnConnectedToServer += SetReady;
                NetRunner.Instance.OnPeerDisconnected += _ => Fail("the server went away");
                NetRunner.Instance.StartClient();
            }
        }
        catch (Exception e) { Fail(e.Message); }             // an async void would lose it
    }

    public override void _Process(double delta)
    {
        _age += delta;
        if (!Ready || _age < _next) return;
        _next += ReportSeconds;
        Report();
    }

    /// <summary>Every five seconds: GD.Print("[soak] metric players 3"), or Fail("no player reached this client").</summary>
    protected virtual void Report() { }

    protected static void Fail(string why) => GD.Print($"[soak] fail {why}");

    void SetReady()
    {
        Ready = true;
        GD.Print("[soak] ready");
    }
}
