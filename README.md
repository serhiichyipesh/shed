<p align="center"><img src="docs/icon.png" width="112" alt=""></p>
<h1 align="center">Shed</h1>
<p align="center">A small native Mac app that clears out what coding agents leave behind,<br>and keeps their skills, connectors and plugins in one place.</p>

![Overview: how much space can be freed](docs/overview.png)

Coding agents make a new worktree for every task. Each one brings its own `node_modules` and build folder, and nobody deletes them after the merge. Shed finds them, checks that the work is merged, and deletes them. You can bring a deleted worktree back.

## Install

**Homebrew** (builds it on your Mac, so macOS opens it without a warning; needs Xcode or its Command Line Tools)

```sh
brew install serhiichyipesh/tap/shed
ln -sfn "$(brew --prefix)/opt/shed/Shed.app" /Applications/Shed.app
```

**DMG**: get [Shed.dmg](https://github.com/serhiichyipesh/shed/releases/latest/download/Shed.dmg) and drag Shed to Applications. It is not notarized by Apple yet, so macOS blocks the first start. Open **System Settings → Privacy & Security** and click **Open Anyway**.

Needs macOS 15 or newer, on Apple silicon or Intel. [GitHub CLI](https://cli.github.com) is needed to see which pull requests are merged.

## Cleaning up

![Worktrees with the state of their pull requests](docs/worktrees.png)

- **Worktrees** from Claude Code, Codex, Cursor, T3 Code, Superset or made by hand, with the state of their pull request.
- **Build folders**, such as `node_modules`, `.next` and `target`.
- **Download caches, old simulators and browsers** of dev tools.
- **Temp folders** agents forgot about.

Shed can also clear out finished work on a schedule. It is off until you turn it on.

### What counts as finished

A worktree is finished only when its pull request is merged, everything is committed, no program uses it, and it holds no `.env` file that differs from the main copy. If Shed cannot check one of these, it does not call the worktree finished.

Unfinished worktrees are never part of **Clear Out**. If you delete one yourself, Shed saves its changes in git and moves the folder to the Trash. **History** brings worktrees back, with the changes that were not committed.

## Your AI tools

![Skills from the official stores](docs/skills.png)

- See every app, plugin, skill, connector (MCP server), agent and hook, and which apps use it.
- Turn one off without losing its settings, copy it to another app, update it or remove it.
- Browse the official stores of Claude, ChatGPT, Cursor, Gemini, Copilot and others together.
- Every install is checked for risky code first. The check reads files and runs nothing. It finds known patterns and is not a guarantee.
- Save your setup in one file for another Mac. Keys are never in it.

## In the terminal

Shed also works as a command, for you and for your agents. Homebrew installs it. With the DMG, turn it on in Settings.

```sh
shed status                    # free space, and what can go
shed clean                     # shows what would be deleted
shed clean --yes               # deletes it
shed restore feat/checkout     # brings a worktree back
shed skills excel              # finds a skill of any app, and the file to read
shed off linear --in codex     # turns a connector off in one app
```

`shed help` lists the rest. Every command takes `--json`. Nothing is deleted without `--yes`.

### Skills without filling the context

Agents load the name and description of every skill they have into each session. With `shed skills <words>` an agent looks a skill up when it needs one, whichever app it was installed for. Add this to your `CLAUDE.md` or `AGENTS.md`:

> Before a specialised task that none of your listed skills fits, run `shed skills <two or three words>` and read the file it names.

## Privacy

Shed has no account, no server and no tracking. It goes online to read the stores, look for updates, load logos and install what you pick, and it asks GitHub about your pull requests through your own `gh`.

## Building

```sh
./build.sh        # builds, tests and installs to ~/Applications
./build.sh dmg    # dist/Shed.dmg for Apple silicon and Intel
```

It is plain Swift and SwiftUI, without dependencies and without an Xcode project. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE). Logos belong to their owners, and Shed is not connected to any of them. [Icons/LICENSE.txt](Icons/LICENSE.txt) lists where they come from.
