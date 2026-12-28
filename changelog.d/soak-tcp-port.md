Fixed: `soak` picks a port that is free for TCP as well as UDP, since a WebSocket server listens on TCP, and warns when `-JunkPps` floods a server that does not listen for UDP.
