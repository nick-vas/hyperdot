Added: `flows` waits for a signal (`wait_signal`) and finds a control by the text the player reads (`"press": "text:Start"`).
`shot -Flow` adds a picture of the screen when a step fails (`test-flows-options.failed.png`, `failed: true` in `shots[]`), and takes one at the end of a flow without a `shot` step, which it refused before.
