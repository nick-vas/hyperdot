using System.Collections.Generic;
using System.Linq;
using Godot;
using Nebula;
using Nebula.Utility.Tools;

/// <summary>Joins Nebula to the kit's `soak`: the kit's flags come after `--`, where Nebula does not look, so read them here.</summary>
public partial class SoakMain : Node
{
    string _role = "";
    double _next = 5;
    double _age;

    public override async void _Ready()
    {
        var args = OS.GetCmdlineUserArgs().Select(a => a.Split('=', 2)).Where(p => p.Length == 2).ToDictionary(p => p[0], p => p[1]);
        _role = args.GetValueOrDefault("--soak-role", "");
        if (_role == "") return;
        if (_role == "server") Env.Instance.StartArgs["server"] = "";    // Nebula reads its role from here
        NetRunner.Instance.OverridePort(int.Parse(args["--soak-port"]));
        if (_role == "server")
        {
            NetRunner.Instance.StartServer();
            if (!NetRunner.Instance.NetStarted) { GD.Print("[soak] fail the server could not open its port (Nebula needs IPv6 support)"); return; }   // StartServer only logs it
            await NetRunner.Instance.CreateWorld(new UUID(), GD.Load<PackedScene>(Env.Instance.InitialWorldScene));
            GD.Print("[soak] ready");
        }
        else
        {
            NetRunner.Instance.OnConnectedToServer += () => GD.Print("[soak] ready");
            NetRunner.Instance.OnPeerDisconnected += _ => GD.Print("[soak] fail the server went away");
            NetRunner.Instance.StartClient();
        }
    }

    public override void _Process(double delta)
    {
        _age += delta;
        if (_role == "" || _age < _next) return;
        _next += 5;
        var runners = GetTree().GetNodesInGroup("runner").Cast<Runner>().ToList();
        GD.Print($"[soak] metric runners {runners.Count}");
        GD.Print($"[soak] metric moved {runners.Sum(r => r.X)}");
        if (_role == "client" && runners.Count == 0) GD.Print("[soak] fail no runner reached this client");
    }
}
