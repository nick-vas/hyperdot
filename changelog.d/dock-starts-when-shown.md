Fixed: on Godot 4.4 the editor dock started Claude Code, and with it the project's SessionStart hooks, at every start of the editor, also
with its tab closed: that Godot shows each dock for a moment while it lays out the editor. The dock now starts its programs once it
has stayed in view for ten frames (dock 0.3.2, #670)
