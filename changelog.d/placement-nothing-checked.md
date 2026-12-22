Changed: the `placement` runner and `placement_check.gd` fail when no level has a node in any group they check, naming the groups the
  levels do have, and warn (`placement-nothing-checked`) about levels, or a limit's group, with nothing in them. They wait for a navmesh
  baked at runtime (and warn, `placement-navmesh-lost`, when Godot's navigation map missed it), and for levels that build or stream
  their content through a method or signal `setup_done` (C#: `SetupDone`), which `chunk_streamer.gd` and `ChunkStreamer.cs` now have (#479).
