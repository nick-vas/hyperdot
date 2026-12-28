# Prediction and rollback: input, corrections, effects, soak metrics

What goes wrong around a working prediction or rollback. From PurrNet Cheetah's guides (read at 0.56.0, not run) and
the C# example; measurements: `${CLAUDE_PLUGIN_ROOT}/docs/multiplayer.md`.

## A tap must not be lost

- The game reads input once a tick; a key pressed and released between two reads is still a press. Collect
  `_unhandled_input` (or `Input.IsActionJustPressed` in `_Process`) into a flag, put it in the next tick's input, clear it
  then. Reading only `IsActionPressed` in the tick loses the tap.
- Send held state and count presses from match state: the simulation keeps the last tick's buttons in its saved state,
  and a press is "down now, up then". A counter fed by key events runs again in every re-simulated tick, and differs
  between machines. A tap is then one tick of "held".

## A server that runs dry

`Server.RepeatWhenStarved` repeats the last input, and gives up after `Server.MaxRepeatTicks` in a row (30, half a second at
60 ticks; the kit's choice): it goes on from the newest inputs that arrived, or the player stands still. Without a limit a player whose
connection dies while running runs until the peer is dropped, and after a hitch of a few ticks on the client every input comes with a
number the server has already guessed, so the player's own input is not heard again (time dilation cures it, slowly). The server also turns an
input that is not a number into no input and counts it in `InputsRejected`; one `NaN` in a position never leaves it.

## Corrections: smooth the picture, not the state

Client-server only (a rollback fighter snaps, SKILL.md section 5). The simulation takes the corrected state at once. The
drawn node keeps the difference as an offset that shrinks to zero, so aim, collision and the next prediction use the
right place. Smoothing the state itself makes every later tick wrong, and the next snapshot corrects it again. Cheetah's guide: half
the error is gone in about 0.7 of the time the machine runs ahead, never more than 75 ms. Skip it for a teleport or a respawn.

## Effects: predicted, undone, confirmed

A re-simulated tick must not play its sound twice, and a wrong guess must be taken back. `Net/RollbackEvents.cs`: the
simulation calls `Raise` in every step and plays nothing; after each `Advance` the game handles what `Drain` returns.

- **Predicted**: play the spark or sound now. **Undone**: fade it out, take the number back.
- **Confirmed**: for what cannot be taken back (a win, an achievement, a save). `WasPredicted` false means nobody
  guessed it: play the effect now, or it is never seen. At 250 ms, 18 of 73 confirmed hits had never been predicted.
- An event is its frame and its value: a hit moved by one frame is one undone and one new, in the same tick.

## Standard `[soak] metric` names

| Metric | Meaning | Healthy |
|---|---|---|
| `repeated_ticks` | Ticks re-simulated, or inputs the server repeated | Above 0 on a bad link: normal |
| `resyncs` | Full state sent again after a mismatch | 0: call `[soak] fail` on any, `-MaxMetricGrowth` lets a single one pass |
| `full_resends` | Every full state sent, whatever the reason | Joins and reconnects only |
| `confirmed_tick` | Newest tick both sides agree on | Keeps rising; fail when it stands still for a few seconds |

With hidden state (a client is not sent another's hand), the client cannot compare what it does not have, so `resyncs` 0 proves
nothing alone: watch `full_resends` and `confirmed_tick` too.

## PurrNet Cheetah

A game can use [Cheetah](https://github.com/PurrNet/Cheetah-Godot) (MIT; its core is binaries without source) instead of building this: it
compiles the game's own scripts into a deterministic simulation with prediction and rollback, and suits physics games that need
rollback. Before choosing it:

- Its physics are its own (Box3D), not Godot's. The first build downloads a compiler of about
  100 MB from purrnet.dev, in CI too.
- It moves fast (0.14.0 on 13 December 2026, 0.56.0 on the 28th): pin the tag.
- With the default room mode an exported game needs a linked PurrNet project. Every machine holds the whole match
  there, so a game with secrets needs a dedicated server, or a player host, who still sees everything.
- Web export is GDScript only.
