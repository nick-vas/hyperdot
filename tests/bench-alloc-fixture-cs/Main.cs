using System;
using System.Threading;
using Godot;

// Allocates nothing per frame by default. --alloc: a small string every frame on the main thread, kept in a field so
// the compiler cannot drop it. --bytes=<n>: an array of n bytes every frame (0: none), for bench -Sweep bytes=0,1024.
// --alloc-worker: a background thread allocates while the main thread does not.
public partial class Main : Node2D
{
    bool _alloc;
    int _bytes;
    byte[] _keptBytes = [];
    string _kept = "";
    Thread? _worker;
    volatile bool _stop;
    object? _workerKept;

    public override void _Ready()
    {
        var args = OS.GetCmdlineUserArgs();
        _alloc = Array.IndexOf(args, "--alloc") >= 0;
        foreach (var arg in args)
            if (arg.StartsWith("--bytes=")) _bytes = int.Parse(arg["--bytes=".Length..]);
        if (Array.IndexOf(args, "--alloc-worker") >= 0)
        {
            _worker = new Thread(() =>
            {
                while (!_stop)
                {
                    _workerKept = new byte[256];
                    Thread.Sleep(1);
                }
            }) { IsBackground = true };
            _worker.Start();
        }
    }

    public override void _Process(double delta)
    {
        if (_alloc) _kept = new string('x', 16);
        if (_bytes > 0) _keptBytes = new byte[_bytes];
    }

    public override void _ExitTree()
    {
        _stop = true;
        _worker?.Join();
    }
}
