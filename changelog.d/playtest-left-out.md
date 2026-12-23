Fixed: `playtest` warns, in the JSON and in `playtest.md`, when session files or lines could not be read and were left out (#572).
A misspelt key or a boolean for a number in `playtest.json` is refused, levels that differ only in case keep their own
settings, and bounds that hold none of an event's places are a warning instead of an empty map (#573).
