Fixed: `init` copied `.mcp.json` and `.claude/settings.json` over a `.bak` that was already there. It keeps it now and writes `.bak1`, `.bak2`
and so on. The README no longer says that the export presets and `.gitignore` are backed up, and lists the files it left out (#668)
