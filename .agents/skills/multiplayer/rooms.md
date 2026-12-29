# Turn-based and room-based games

Party, voting, board, card and puzzle games: players sit in rooms, the server owns every room, and a change arrives in
tenths of a second without anyone minding. No prediction, interpolation, rewinding or fixed tick. Measured on Godot 4.8.0;
a small working example (GDScript, WebSocket, rooms, seats, a bot) is `${CLAUDE_PLUGIN_ROOT}/tests/soak-fixture-ws`;
it leaves out the `auth_callback`, TLS, rate limits, saving the token to disk and giving up the seat of a player who stays away.

## The model

- **Commands up, whole rooms down.** A client asks (`vote(turn, choice)`); the server checks sender, seat, phase and value,
  changes the room, and sends each player in it a full snapshot, all `reliable`. A lost, late or repeated snapshot cannot
  leave a client wrong, and a late joiner or a returning player needs no code of their own. Deltas only once a measured
  snapshot is too big.
- **The turn number goes with the command.** A vote that was on its way when the turn ended is then refused, not counted
  for the next turn. Answer a refusal with a snapshot, so the client's screen corrects itself.
- **One snapshot per player.** Leave out what that player may not see (others' hands, votes before the reveal): what is
  sent can be read, whatever the screen shows.
- **The server owns the clock.** Send the seconds left in the turn, not a time of day; clients count down and the server ends it.
- **Rooms are data**, a dictionary of code to state in one process, not a scene each. Send with `rpc_id` to the room's
  players: a bare `rpc()` reaches every room. Free a room once it has been empty for the reconnect grace.
- Keep the rules (state, command, new state) free of nodes and sockets, so tests play a whole match without a network.

## The transport: WebSocket

A Web build needs it (browsers have no UDP sockets, so no ENet), and it suits turns: it is TCP, so packet loss shows as
delay. C# has no Web export, so a game that also ships to the Web is GDScript on both ends. Pages served over https only
connect to `wss://`: end TLS in a reverse proxy, and set that proxy's idle timeout above the heartbeat below.

- `SceneMultiplayer.server_relay = false` on the server, before it gets its peer. Clients do not talk to each other here, and with the relay on
  (the default) the engine tells every client of every departure, on sockets that are closing too: eight bots leaving
  together logged `ready_state != STATE_OPEN` errors with no line of the game's in them.
- Before a send, check that the player is in `multiplayer.get_peers()` **and** that
  `peer.get_peer(id).get_ready_state() == WebSocketPeer.STATE_OPEN`. When several players drop at once, the first
  `peer_disconnected` runs while the others' sockets are already closing.
- **A silent peer is never dropped by default** (a phone out of range, a laptop lid closed): `heartbeat_interval` is 0.
  Set it on the server for each peer as it connects: `peer.get_peer(id).heartbeat_interval = 10.0`. A peer that answers nothing for an
  interval is dropped, so it must be longer than the outage players should survive: with 1 s, a blackout dropped the player
  after 1.5 s; with 0, never. **The client needs its own**, or it shows a frozen board after the server dropped it: with none
  it had noticed nothing after 40 s. Once connected: `peer.get_peer(1).heartbeat_interval = 10.0`. Connect that
  handler once, not at every attempt.
- **In a Web build the client's `heartbeat_interval` does nothing** (Godot's class reference: browsers do not allow it). Have
  the server send a small message every few seconds, and the client reconnect when nothing came for two or three of them.
- **A message over 65,535 bytes is not sent**: the server logs `ERR_OUT_OF_MEMORY` and the client keeps its old board. The
  limit counts what is still queued for that player. Measure the biggest snapshot (`var_to_bytes(snapshot).size()`), and
  raise `outbound_buffer_size` on the server and `inbound_buffer_size` on the clients before `create_server` and `create_client`.

## Seats and reconnecting

- A seat belongs to a token, not to a peer id, which changes with every connection. The server makes it
  (`Crypto.new().generate_random_bytes(16).hex_encode()`), sends it to that player only, and the client saves it in `user://`.
- On a drop, clear the seat's peer id and keep the seat for a grace (a minute or two); play on without its vote. On the
  token's return, put the new peer in the seat and send the snapshot. If the old connection still looks alive, the new one
  wins: tell the old it was replaced, and close it a second later (a message sent right before
  `disconnect_peer` did not arrive). A client told so does not reconnect, or two tabs with one token evict each
  other forever.
- Clients retry with growing, randomised waits, or a server restart gets everyone in the same second.
- Check the build in the `auth_callback` as SKILL.md section 4 says; the room code and token come after it.

## Limits on a small server

One process holds every room, so one abuser reaches everyone. Set, and test, a cap on: rooms, seats a room (one a connection), open
connections, connections and rooms per address, commands a second per player (`servers`
section 4), the length of names and drawings. Refuse a connection over the cap in the server's
`peer_authenticating` signal, counting `get_peers()` and `get_authenticating_peers()`: the `auth_callback` runs only when a
client sends something, so silent sockets never reach it. (The signal fires only when an `auth_callback` is set.) Room codes are guessable: limit wrong tries per address. Behind a reverse
proxy every address is the proxy's, so limit addresses there. A server without C# cannot catch SIGTERM: `servers` section 1.

## Prove it

`NetSim` cannot run this game: it replaces the peer and the `auth_callback`. Two templates do, on the real sockets:

- `${CLAUDE_PLUGIN_ROOT}/ci/godot/templates/netsim/lag_proxy.gd` in the tests: a TCP relay between clients and server,
  with `latency`, `jitter`, `blackout(seconds)` and `cut()`.
- `${CLAUDE_PLUGIN_ROOT}/ci/godot/templates/soak/soak_bot.gd` in the game: a bot for `soak` that joins, plays, drops together with
  the others and comes back; the game adds `_host`, `_join` and `_act`. `--soak-time-scale=8` plays eight times the turns.

```powershell
pwsh ${CLAUDE_PLUGIN_ROOT}/ci/godot/hyperdot.ps1 soak -Clients 8 -Seconds 600 -MaxGrowthMbPerHour 50 -MaxMetricGrowth objects=1000 -RequireCleanStop -StopByFile -GameArgs --soak-time-scale=8 -Json -Quiet
```

- [ ] at 300 ms round trip: a whole match plays, and a vote sent as the turn ends is refused, not counted for the next
- [ ] a late joiner gets the board; each player's snapshot holds nothing hidden from them:
      play the match twice with only the secret changed (two hands or votes swapped, the public result the same) and compare
      the snapshots the server builds for an observer, up to the reveal; any difference is a leak (`NetSim`'s
      `sent_to` does this for ENet games)
- [ ] a 5 second blackout drops nobody, and the board is right afterwards
- [ ] after `cut()`, the token gives the same seat and score back; a wrong token does not
- [ ] all players of a room drop at once: no engine error, and the room is freed after the grace
- [ ] one room, connection and command over each cap is refused, and the rest play on
- [ ] the biggest possible room's snapshot is under the buffer size
- [ ] `soak`: memory and `objects` flat over hours, rooms freed (print `rooms` as a metric), and a clean stop
