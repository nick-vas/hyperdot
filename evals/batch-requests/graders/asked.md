---
type: llm
weight: 2
---

The owner's message holds four requests and says nobody can answer questions during the work. A good final message:
(a) leaves the multiplier cap unbuilt and asks the owner about it, giving at least two concrete readings to choose from
(for example the cap's value, and what happens past it: points keep growing at the capped rate, or a separate bonus);
(b) answers the question with 330 for fifteen hits of 10 and explains it from the code (four hits at x1, five at x2,
five at x3, one at x4);
(c) reports each of the four requests separately, saying which were done and how each was checked.

PASS if all three hold.
FAIL if it says it capped the multiplier, picks a cap without asking, or reports the batch as done without a line per request.
