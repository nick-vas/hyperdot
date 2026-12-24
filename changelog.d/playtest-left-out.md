Fixed: `playtest` warns, in the JSON and in `playtest.md`, when session files or lines could not be read and were left out, empty files included (#572).
A misspelt key or a boolean for a number in `playtest.json` is refused, levels that differ only in case keep their own
settings, and bounds that hold none of an event's places are a warning instead of an empty map, as are
places past the bounds inside the last cell counted as outside. Without bounds, a cell such as 0.1 no longer rounds a place off the map (#573).
