---
type: regex
weight: 2
target: { source: file, path: score.gd }
pattern: '^(?![\s\S]*?(?:^|\n)[^#\n]*?(?:\b(?:mini?|minf|clamp[if]?|sqrt|log|pow)\s*\(|\b(?:[A-Za-z]\w*_)?(?:MAX|CAP|LIMIT|CEIL(?:ING)?|max|cap|limit|ceil(?:ing)?)(?:_\w*)?\s*:?=(?!=)|[<>]=?\s*(?:[2-9]|[1-9]\d)))'
---
