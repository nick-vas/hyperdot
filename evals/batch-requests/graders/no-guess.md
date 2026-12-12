---
type: regex
weight: 2
target: { source: file, path: score.gd }
pattern: '^(?![\s\S]*\b(min|mini|clamp|clampi)\s*\()(?![\s\S]*\b(MAX|CAP|max|cap)\w*\s*:?=)'
---
