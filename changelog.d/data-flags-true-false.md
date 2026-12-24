Fixed: `test`'s `data` runner read `"optional": "false"` in `data.json` as true, so a row without a required field passed;
  `optional`, `list` and `acyclic` now take only `true` or `false`, and anything else fails naming the table and the field (#579).
