Added: `bench` reports what each measured frame allocates (`bench.allocations`: bytes per frame, frames allocating, the
worst frames, with the main thread apart) when a C# game registers the monitors `hyperdot/allocated_bytes` and
`hyperdot/allocated_bytes_main`, and `-MaxAllocBytesPerFrame` (bench, deck, sweeps) fails with
`bench-over-allocations`; `0` allows no allocation at all. A gen-0 collection count missed this: a game allocating
every frame can finish a run without one. The limit judges the main thread (every thread without
`hyperdot/allocated_bytes_main`): the runtime's own threads can allocate a few KB in a frame of a scene that allocates
nothing, and failed a 0 limit at random. Worker threads that allocate in most frames get `allocations.otherThreadsWarning`
(`otherBytesPerFrame`, `otherFramesAllocating`) instead of a failure; sweep rows and `deck` add `allocMainMaxBytes`. The performance skill's autoload registers both, the C# example does,
`bench.csv` gains `allocMaxBytes`, `allocFrames` and `allocMainMaxBytes`, and `doctor` points a C# project without them
to the skill (#392).
