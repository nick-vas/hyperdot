Changed: `test -Coverage` and `-MinCoverage` also cover GDScript that GUT tests run.
A game with C# and GUT tests gets its GDScript lines added to the total, so an existing `-MinCoverage` may fail. The GUT tests run a second time, on a marked throwaway copy; the verdict of the tests stays that of the normal run. A GDScript game needs the .NET SDK for the report.
