Fixed: the `data` runner no longer drops a rule that `data.json` misspells and passes (#528). An unknown key or `type` fails with the table, the field and the near name (`minimum`: did you mean `min`?); `min` or `max` on
  something that is not a number fails, and so does a `data.json` that lists no table. A table without rows is a warning, `table-empty`. Keys that start with `$` are comments.
