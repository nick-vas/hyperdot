using Chickensoft.LogicBlocks;

namespace Example.Core.Phases;

/// <summary>Serve, play, pause and game over as a LogicBlock: each state lists the inputs it takes, and ignores the rest.</summary>
public sealed class RunFlow : LogicBlock
{
    public RunFlow(int lives)
    {
        Blackboard.Set(new Lives { Left = lives });
        Set(new RunPhase.Serving()); Set(new RunPhase.Playing()); Set(new RunPhase.Paused()); Set(new RunPhase.GameOver());
    }

    public sealed class Lives { public int Left; }
}

public abstract record RunPhase : LogicBlockState
{
    public readonly record struct Launch;
    public readonly record struct BallLost;
    public readonly record struct TogglePause;
    public readonly record struct ShowServe(int LivesLeft);
    public readonly record struct ShowGameOver;
    public readonly record struct SetPaused(bool On);

    public sealed record Serving : RunPhase, IGet<Launch>
    {
        public Serving() => this.OnEnter(() => Output(new ShowServe(Get<RunFlow.Lives>().Left)));
        public Type On(in Launch input) => To<Playing>();
    }

    public sealed record Playing : RunPhase, IGet<BallLost>, IGet<TogglePause>
    {
        public Type On(in BallLost input) => --Get<RunFlow.Lives>().Left > 0 ? To<Serving>() : To<GameOver>();
        public Type On(in TogglePause input) => To<Paused>();
    }

    public sealed record Paused : RunPhase, IGet<TogglePause>
    {
        public Paused() { this.OnEnter(() => Output(new SetPaused(true))); this.OnExit(() => Output(new SetPaused(false))); }
        public Type On(in TogglePause input) => To<Playing>();
    }

    public sealed record GameOver : RunPhase
    {
        public GameOver() => this.OnEnter(() => Output(new ShowGameOver()));
    }
}
