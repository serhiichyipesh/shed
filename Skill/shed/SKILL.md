---
name: shed
description: Finds skills of any app on this Mac, frees disk space and manages AI tools with the `shed` command. Use when a task needs a skill you do not have, or when the user wants to clean up old worktrees, build folders or caches, get a deleted worktree back, or list, check, install, update, turn off or remove skills, MCP servers (connectors), plugins, agents, hooks and AI apps.
---

# Shed

`shed help` lists every command. Add `--json` to any of them for data you can parse.

## Cleaning up

1. `shed status` shows free space and what can go, by group.
2. `shed clean <group or name>` lists what would be deleted. It deletes nothing yet.
3. Show the user that list and ask. Only then run the same command with `--yes`.

Groups: `done` (merged worktrees, old temp folders), `build` (build folders not used for a week), `cache` (downloads itself again), `old` (simulators and emulators, which can hold the user's data), `review` (unfinished worktrees, saved in git and moved to the Trash).

`shed restore <name>` brings a deleted worktree back with its uncommitted changes. `shed history` lists them.

## Managing tools

- `shed tools skills`, `shed info <name>`, `shed check`
- `shed off <name> --in codex` turns something off and keeps its settings. Prefer it to uninstalling.
- `shed search <words>`, then `shed install <name> --in claude,cursor`

## Finding a skill

`shed skills <words>` finds a skill of any app on this Mac and prints the file to read. Use it before a specialised task when none of your own skills fits.

## Rules

- Never add `--yes` to `clean` or `uninstall` before the user agreed to that exact list.
- Never add `--allow-red-flags` yourself. Show the user the flagged line and let them decide.
- Do not ask for keys in chat. Tell the user which `--key` a connector needs, or let them install it in the Shed app.
- After installing or switching something, tell the user to restart open sessions.
