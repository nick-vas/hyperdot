Fixed: a flow's `contains` on a list compared text, so `"nan"` was found in `["banana"]`; it now looks for an equal member,
  or for a key in a dictionary, so a flow that matched part of a printed list needs the whole member. A `seed` that is not a whole number fails instead of being read as another number (#578).
