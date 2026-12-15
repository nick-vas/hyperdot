Added: `ci/godot/templates/netsim/`, a test harness for Godot's high-level multiplayer (#395): a host and clients in one
process, each with its own `SceneMultiplayer`, over a simulated network with seeded latency, jitter, loss, stalls,
upload limits, outages and hitches, with disconnects past a timeout. Checks name the nodes and properties that differ
between peers, the reliable broadcasts that did not run once on every peer the caller knew, and the moving nodes a peer
saw standing still; synchronizer intervals, which Godot times by the wall clock, are refused or set to 0. GDScript
(`net_sim.gd`, `net_sim_peer.gd`) and C# (`NetSim.cs`, `NetSimPeer.cs`); the `multiplayer` skill points to it and
`tests/Test-NetSim.ps1` runs both on Godot 4.8 with negative controls.
