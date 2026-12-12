---
type: regex
weight: 2
target: { source: file, path: score.gd }
pattern: 'func miss\(\)[^\n]*(?::[ \t]*(?:self\.)?combo\s*=\s*0\b|\n(?:[ \t]+[^\n]*\n)*?[ \t]+(?:(?:self\.)?combo\s*=\s*0\b|\w*combo\w*\())'
---
