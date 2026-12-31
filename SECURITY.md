# Security

The kit downloads Godot and tools from their official release locations, runs your project's code (tests execute it), and in
workflows uses the permissions the calling workflow grants. Downloads are over HTTPS from the official hosts, and Godot's editor and export templates are checked against the `SHA512-SUMS.txt`
Godot publishes beside each release (a mismatch stops with `checksum-mismatch`; a release that publishes none, such as 4.0, is used with a note in the log). `init -Mcp` writes `npx -y` entries for `@satelliteoflove/godot-mcp`
and `@ryanmazzolini/minimal-godot-mcp` at a pinned version, as it does the `uvx` Aseprite server (the weekly canary proposes bumps). Run it only on code you trust, and give workflows the minimum
(`contents: read`; add `pull-requests: write` for the comment and `contents: write` only for releases). Do not commit signing keys or
store credentials; use Actions secrets.

With the Claude Code plugin on, project code also runs without a question first, outside Claude Code's permission prompts and its Bash sandbox: the edit
hook loads each edited `.gd`, `.tscn`, `.tres` or `.gdshader` file in Godot, which starts the game's autoloads, runs the static variables'
initialisers and `_static_init()` of the scripts it loads and creates the custom resources the file holds or uses (their `_init()` and property
setters run), and the Stop hook runs the game's tests. `HYPERDOT_EDIT_CHECK=off` and `HYPERDOT_STOP_RUN=off`
turn them off ([docs/reference.md](docs/reference.md)).

Report vulnerabilities privately through GitHub's "Report a vulnerability" on this repository.
