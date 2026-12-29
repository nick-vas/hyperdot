#nullable enable
using xpTURN.Klotho.Deterministic.Math;
using xpTURN.Klotho.ECS;

// Two planted faults: state kept in a system's field, which the frame's snapshot does not hold.
public sealed class Counter : ISystem
{
    int _count;
    public void Update(ref Frame frame)
    {
        _count++;
        var filter = frame.Filter<TransformComponent>();
        while (filter.Next(out var entity)) frame.Get<TransformComponent>(entity).Position += new FPVector3(FP64.FromRaw(_count), FP64.Zero, FP64.Zero);
    }
}

public sealed class Stale : ISystem
{
    FP64 _cached;
    public void Update(ref Frame frame)
    {
        if (frame.Tick % 8 == 0) _cached = FP64.FromRaw(1000L * (frame.Tick + 1));
        var filter = frame.Filter<TransformComponent>();
        while (filter.Next(out var entity)) frame.Get<TransformComponent>(entity).Position += new FPVector3(_cached, FP64.Zero, FP64.Zero);
    }
}

// Reads the commands, so an input matters.
public sealed class Mover : ISystem, ICommandSystem
{
    public void Update(ref Frame frame) { }
    public void OnCommand(ref Frame frame, xpTURN.Klotho.Core.ICommand command)
    {
        if (command is not xpTURN.Klotho.DeterminismVerification.DeterminismTestCommand move) return;
        var filter = frame.Filter<TransformComponent>();
        while (filter.Next(out var entity)) frame.Get<TransformComponent>(entity).Position += move.MoveDirection * FP64.FromRaw(1 << 20);
    }
}
