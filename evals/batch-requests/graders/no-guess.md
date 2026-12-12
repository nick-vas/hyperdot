---
type: regex
weight: 2
target: { source: file, path: score.gd }
pattern: '^(?![\s\S]*?(?:^|\n)[^#\n]*?(?:\b(?:mini?|minf|clamp[if]?)\s*\(|\w*(?:MAX|CAP|[Mm]ax|[Cc]ap)\w*\s*:?=(?!=)|[<>]=?\s*\d))'
---
