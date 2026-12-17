using System.Text.Json;
using Example.Core.Feel;
using Example.Core.Platformer;
using Xunit;

namespace Example.Core.Tests;

// Animation cancelling as data: a light attack of 6 startup, 3 active and 12 recovery ticks (21 in all, at 60 Hz) whose
// dodge window opens on its first active tick (hit confirm) and closes 4 ticks into recovery, and whose next hit chains
// from tick 9 to 14. Each window is checked to the tick, like the jump buffer in ForgivenessTests: its first and last
// ticks work, the ticks either side do not, and a press just before the window is kept by the buffer.
public class CancelWindowsTests
{
    static readonly MoveData Jab = new("jab", Startup: 6, Active: 3, Recovery: 12,
        [new CancelWindow("dodge", From: 6, To: 12), new CancelWindow("cross", From: 9, To: 14)]);
    static readonly MoveData Cross = new("cross", 8, 3, 16, []);
    static readonly MoveData Dodge = new("dodge", 0, 0, 18, []);

    static MoveRunner Runner(int bufferTicks = 12) => new([Jab, Cross, Dodge], bufferTicks);

    /// <summary>Starts a jab, then presses <paramref name="press"/> on the jab's tick <paramref name="atTick"/>;
    /// returns the jab tick the pressed move started on, or -1 if the jab ran to its end without it.</summary>
    static int CancelTick(string press, int atTick, int bufferTicks = 0)
    {
        var runner = Runner(bufferTicks);
        Assert.Same(Jab, runner.Tick("jab"));
        for (int tick = 1; tick < Jab.Length; tick++)
        {
            var started = runner.Tick(tick == atTick ? [press] : []);
            if (started is not null) return started.Name == press ? tick : throw new Xunit.Sdk.XunitException($"{started.Name} started");
        }
        return -1;
    }

    [Fact]
    public void A_free_character_starts_a_move_on_the_tick_it_is_pressed()
    {
        var runner = Runner();
        Assert.Null(runner.Tick());
        Assert.Same(Jab, runner.Tick("jab"));
        Assert.Equal(0, runner.MoveTick);
        Assert.True(Jab.IsActive(6) && Jab.IsActive(8) && !Jab.IsActive(5) && !Jab.IsActive(9));
    }

    [Theory]
    [InlineData(6, 6)]    // the first tick of the window: the hit's first active tick
    [InlineData(12, 12)]  // its last tick
    [InlineData(13, -1)]  // one tick late: the jab plays out
    public void Dodge_cancels_only_inside_its_window(int pressTick, int expected) =>
        Assert.Equal(expected, CancelTick("dodge", pressTick));

    [Fact]
    public void Without_a_buffer_a_press_one_tick_early_is_lost() => Assert.Equal(-1, CancelTick("dodge", 5));

    [Theory]
    [InlineData(5, 6)]   // one tick early: performed when the window opens
    [InlineData(1, 6)]   // five ticks early, inside a 6-tick buffer
    public void A_buffered_press_waits_for_the_window(int pressTick, int expected) =>
        Assert.Equal(expected, CancelTick("dodge", pressTick, bufferTicks: 6));

    [Fact]
    public void A_buffered_press_older_than_the_buffer_is_dropped() =>
        // Pressed on tick 1 with a 4-tick buffer: it expires on tick 5, a tick before the window opens.
        Assert.Equal(-1, CancelTick("dodge", 1, bufferTicks: 4));

    [Fact]
    public void A_move_with_no_window_into_it_cannot_cancel()
    {
        // The jab lists no window into itself: mashing jab never restarts it, the press waits for the jab to end.
        var runner = Runner(bufferTicks: 30);
        runner.Tick("jab");
        for (int tick = 1; tick < Jab.Length; tick++) Assert.Null(runner.Tick(tick == 10 ? ["jab"] : []));
        Assert.Same(Jab, runner.Tick());   // the first free tick, 21, takes the buffered press
    }

    [Fact]
    public void A_combo_chains_inside_its_window_and_the_chained_move_has_its_own_windows()
    {
        Assert.Equal(9, CancelTick("cross", 9));
        Assert.Equal(14, CancelTick("cross", 14));
        Assert.Equal(-1, CancelTick("cross", 15));
        // The cross lists no dodge window: once it starts, a dodge waits for it to end.
        var runner = Runner(bufferTicks: 0);
        runner.Tick("jab");
        for (int tick = 1; tick < 9; tick++) runner.Tick();
        Assert.Same(Cross, runner.Tick("cross"));
        Assert.False(runner.CanStart("dodge"));
    }

    [Fact]
    public void One_press_is_one_move()
    {
        var runner = Runner(bufferTicks: 12);
        runner.Tick("jab");
        for (int tick = 1; tick < 6; tick++) runner.Tick(tick == 4 ? ["dodge"] : []);
        Assert.Same(Dodge, runner.Tick());          // tick 6: the buffered dodge
        for (int tick = 1; tick <= Dodge.Length; tick++) Assert.Null(runner.Tick());   // and no second dodge after it
    }

    [Fact]
    public void Two_presses_on_one_tick_take_the_window_listed_first()
    {
        var runner = Runner(bufferTicks: 0);
        runner.Tick("jab");
        for (int tick = 1; tick < 9; tick++) runner.Tick();
        Assert.Same(Dodge, runner.Tick("cross", "dodge"));   // the jab lists dodge before cross
    }

    [Fact]
    public void Frame_data_reads_from_json_with_the_same_numbers()
    {
        const string json = """
            {"Name":"jab","Startup":6,"Active":3,"Recovery":12,
             "Cancels":[{"Into":"dodge","From":6,"To":12},{"Into":"cross","From":9,"To":14}]}
            """;
        var jab = JsonSerializer.Deserialize<MoveData>(json)!;
        Assert.Equal(Jab.Length, jab.Length);
        Assert.Equal(Jab.Cancels, jab.Cancels);
    }

    [Fact]
    public void A_move_whose_data_lists_no_cancels_cannot_be_cancelled()
    {
        // JSON without "Cancels" sets the constructor parameter to null; the move must still play, uncancellable.
        var heavy = JsonSerializer.Deserialize<MoveData>("""{"Name":"heavy","Startup":10,"Active":4,"Recovery":20}""")!;
        Assert.Empty(heavy.Cancels);
        var runner = new MoveRunner([heavy, Dodge], bufferTicks: 0);
        Assert.Same(heavy, runner.Tick("heavy"));
        Assert.False(runner.CanStart("dodge"));
        for (int tick = 1; tick < heavy.Length; tick++) Assert.Null(runner.Tick("dodge"));
        Assert.Same(Dodge, runner.Tick("dodge"));
    }

    [Fact]
    public void Windows_in_seconds_convert_with_the_tick_rate() =>
        // A 0.1 s window is 6 ticks at 60 Hz and 12 at 120 Hz: build frame data from seconds when the rate may change.
        Assert.Equal((6, 12), (Forgiveness.Ticks(0.1), Forgiveness.Ticks(0.1, tickRate: 120)));
}
