Added: `test -PlantBugs <n>` checks whether a game's tests would notice a bug (#582): after a green run it plants up to n
in the changed lines (`-PlantIn all`: in all code), one at a time in a throwaway copy, and lists as warnings those that no
GUT or plain .NET test notices.
