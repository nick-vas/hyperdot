# Hyperdot Dock

A chat with Claude Code inside the Godot editor, with Hyperdot's test results, commands and skills beside it. The add-on is in
[`addons/hyperdot_dock`](../addons/hyperdot_dock).

Unofficial; not affiliated with or endorsed by Anthropic. Based on [Agent Dock](https://github.com/raising-heart/godot-agent-addons)
by raising-heart (MIT).

## Install

You need Godot 4.4+ and:

- **Claude Code**, logged in: run `claude auth login` once in a terminal.
- **Hyperdot**: installed as a Claude Code plugin, or in the project's folder or one above it.
- **PowerShell** (`pwsh`), which Hyperdot runs on.

Copy `addons/hyperdot_dock` into your game's `addons` folder and turn on **Hyperdot Dock** in Project Settings > Plugins. The dock
appears at the top right. Without Hyperdot or PowerShell the chat still works, and the dock says what is missing.

The dock is for the editor only: add `addons/hyperdot_dock/*` to the exclude filter of your export presets, or it ships with your
game. `doctor` warns about a preset that leaves it in.

## What it does

**Chat**
- Enter sends, Shift+Enter adds a line, Up brings back what you sent, Esc stops Claude.
- Type `/` for every command and skill, `@` for the project's files.
- You can write while Claude works: it reads your message at its next step.
- Claude sees the open scene, the selected nodes and the script you have open. Turn this off under **⋯**.
- File names in replies open in the editor.
- **Chats** goes on with an earlier chat about the project.
- **undo…** beside each of your messages takes back Claude's file changes since then, goes back to before the message, or both. It
  first names the files. Each becomes as it was before the message, so your own later changes to those files go too. What
  Claude's commands and subagents changed is not taken back.

**Pictures and files**
- Every picture Claude looks at, such as a screenshot of the game, is shown in the chat. Click it to enlarge.
- Attach files with **Attach**, by dropping them from the FileSystem dock, or by pasting a picture.

**When Claude needs you**
- Before it changes a file or runs a command it shows the change and waits: **Allow**, always allow, **Deny**, or tell it what
  to do instead. "Always allow" names every rule it adds, and whether it holds for this chat, this project or all your projects;
  it is not offered when the rules are too long to read at a glance. Invisible characters in a command are shown as codes.
- Questions with one or several choices, or your own answer.
- Plans to approve, and forms from MCP servers.
- The editor asks for attention when you are in another window.

**Choices**
- What Claude may do without asking, the model, and the effort. They apply at once, also in the middle of a reply.
- The tokens left in this chat and, on a Claude plan, how much of its limit is left. Hover for more.
- MCP servers on and off, under **⋯**.

**Hyperdot**
- The last test result, **Run tests**, and what failed. Click a failure to open its line.
- **Commands** and **Skills** put one of Hyperdot's in front of your message. Nothing is sent until you press Enter.
- The round arrow updates Hyperdot. See below.

Claude's own task list, and the subagents and commands it runs in the background, appear above the message box while there are any.

## While you play and edit

- Sending a message does not stop your running game, and Claude is told that it runs. The game keeps the scripts and scenes it has
  loaded: start it again to see a change.
- Open scenes show Claude's changes at once. So do scripts, when **Auto Reload Scripts on External Change** is on in the Editor
  Settings (some older versions of Godot have it off).
- Your open scenes and scripts are saved before a message is sent. When you and Claude both changed one, or an open shader,
  nothing is saved: the dock names the file, and Godot asks which version to keep. The dock
  cannot save everything by itself (a shader without a changed scene, or a script in an older Godot without an open scene): then it
  says what Claude does not see.

## Updating

The round arrow beside **Run tests** updates Hyperdot the way it was installed: through Claude Code when it is Claude Code's
plugin, with `git pull` when it is a clone of its own. A Hyperdot that is part of your game's repository is left alone; update
it there.

The dock keeps no list of what Hyperdot offers. It asks Hyperdot when it starts, after an update, and when Hyperdot's files
change in another way. New commands and skills appear in the menus, and Claude loads them in the same chat.

When the updated Hyperdot has a newer dock, the arrow becomes **Restart**: it puts that dock in the place of this one and restarts
Godot. The old files are kept in `.godot/hyperdot_dock_<version>_<time>`.

## With a Godot MCP server

The dock needs none, but Claude uses the ones your project has ([mcp.md](mcp.md)). A server such as godot-mcp serves one Claude at a time. With
Claude open in a terminal too, the second one is told that another client is connected. Close one of them, or turn the server
off in the dock under **⋯**.

## Settings

Editor Settings > Hyperdot Dock:

| Setting | For |
|---|---|
| Claude Path, Pwsh Path | The programs, when the dock does not find them |
| Hyperdot Path | `ci/godot/hyperdot.ps1` of a Hyperdot that is somewhere else |
| Model, Effort, Permission Mode | What the menus last chose |
| Send Editor Context, Save Scenes Before Sending | On by default |

## What it starts

When the dock is first shown it starts `claude`, and `pwsh` for Hyperdot's `help` and `status`. Only the update arrow runs `git` or
fetches anything from the internet itself. An editor in which the dock stays hidden starts nothing (tested on
Godot 4.4 and 4.8). Nothing is sent to Claude before your first message. Your login stays with Claude Code; the dock never reads it.

Claude Code runs the hooks of the project as soon as it starts, such as a `SessionStart` hook in `.claude/settings.json`, and in the
dock it does not ask first whether you trust the folder. Look through a project from someone else before you open it in Godot with
plugins turned on: its editor plugins can run code too.

## What it leaves out

- **Skipping every permission question**: too easy to turn on by accident in an editor.
- **Suggested next messages**: they cost an extra request after each reply.
- **Fast mode**: it costs extra, and could not be tested without an account.
- **Voice, and chats in the cloud**: they belong to Claude's own apps.
- **Dropping files from outside Godot**: Godot imports those into the project itself. Use **Attach**.

## Tested

`tests/Test-Dock.ps1` drives the dock in a real editor with the real Claude Code, against a stand-in for Claude's server with
scripted replies, so it needs no account. It runs on Linux, by hand. Measured on Godot 4.8.0 and 4.4.0. **Not tried yet**: Windows, macOS,
and a chat with a real Claude login.
