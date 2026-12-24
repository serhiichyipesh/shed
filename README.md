<div align="center">

<img src="docs/icon.png" width="120" alt="">

# Shed

**Your coding agents never clean up. Shed does.**

A small native Mac app that clears out the worktrees, build folders and caches<br>that Claude Code, Codex and Cursor leave behind. It checks that the work is merged first.

[Website](https://serhiichyipesh.github.io/shed/) · [Download](https://github.com/serhiichyipesh/shed/releases/latest/download/Shed.dmg) · [Install](#install) · [Command line](#command-line) · [Contributing](CONTRIBUTING.md)

[![Release](https://img.shields.io/github/v/release/serhiichyipesh/shed?label=release&color=f0a23f)](https://github.com/serhiichyipesh/shed/releases/latest)
[![Build](https://img.shields.io/github/actions/workflow/status/serhiichyipesh/shed/build.yml?branch=main&label=build&logo=github)](https://github.com/serhiichyipesh/shed/actions/workflows/build.yml)
[![macOS 15+](https://img.shields.io/badge/macOS-15%2B-black?logo=apple)](#install)
[![Swift](https://img.shields.io/badge/Swift-no_dependencies-f05138?logo=swift&logoColor=white)](#build-it-yourself)
[![License: MIT](https://img.shields.io/badge/license-MIT-3b82c4)](LICENSE)

<br>

<img src="docs/demo.gif" width="860" alt="Shed finds 28.7 GB, shows which worktrees are merged, clears them out, and lists them in History, where they can be brought back">

</div>

## Why

An agent makes a new worktree for every task. Each one gets its own `node_modules` and its own build folder. The pull request gets merged, and the folder stays. A few weeks later your disk is full, and you no longer know which of those folders still matter.

Shed knows. It asks git and GitHub about each one, and shows you what is safe to delete.

## Install

```sh
brew install serhiichyipesh/tap/shed
```

To see Shed in your Applications folder, link it there once:

```sh
ln -sfn "$(brew --prefix)/opt/shed/Shed.app" /Applications/Shed.app
```

<details>
<summary><b>Without Homebrew</b></summary>
<br>

Download [Shed.dmg](https://github.com/serhiichyipesh/shed/releases/latest/download/Shed.dmg) and drag Shed to Applications.

Apple has not notarized it yet, so macOS blocks the first start. Open **System Settings → Privacy & Security** and click **Open Anyway**. You do this once.

</details>

Shed needs macOS 15 or newer, on Apple silicon or Intel. To see which pull requests are merged, it uses the [GitHub CLI](https://cli.github.com) you are signed in to.

## What it clears out

| | |
|:--|:--|
| **Worktrees** | From Claude Code, Codex, Cursor, T3 Code, Superset, or made by hand |
| **Build folders** | `node_modules`, `.next`, `target` and others you have not used for a week |
| **Download caches** | npm, Homebrew, pip, Xcode and other tools. They download again when needed |
| **Old simulators and browsers** | Off until you tick them, because they can hold your data |
| **Temp folders** | The ones agents made and forgot |

### It never guesses

A worktree counts as finished only when **all** of this is true:

- its pull request is merged
- everything in it is committed
- no program is using it
- every ignored file in it is also in your main copy, or can be made again (`node_modules`, `dist` and other build output, caches and logs)

If Shed cannot check one of these, the worktree stays.

![Finished worktrees at the top, unfinished ones below](docs/worktrees.png)

> [!TIP]
> Cleared out the wrong one? **History** brings a worktree back, with the changes you had not committed and the ignored files that existed nowhere else.

### From the menu bar

<img src="docs/menu-bar.png" width="490" alt="The Shed menu in the Mac menu bar, with 28.7 GB that can go">

See what can go and clear it out without opening the app. When your disk is almost full, the free space shows next to the icon. Shed can also clear out finished work on a schedule. That is off until you turn it on.

## Your AI tools, in one place

![Skills from the official stores of Claude, ChatGPT and Gemini](docs/skills.png)

- **See everything you have.** Apps, plugins, skills, connectors (MCP servers), agents and hooks, and which app uses each one.
- **Turn things off without losing them.** Or copy them to another app, update them, or remove them.
- **Browse the official stores together.** Claude, ChatGPT, Cursor, Gemini, Copilot and more.
- **Know what you install.** Shed reads the files first and points at risky lines. It is a check for known tricks, not a guarantee.
- **Move to a new Mac.** Your whole setup goes in one file, without your keys.

## Command line

Everything the app does, for you and for your agents. Nothing is deleted without `--yes`, and every command takes `--json`.

```sh
shed status                    # free space, and what can go
shed clean                     # shows what would be deleted
shed clean --yes               # deletes it
shed restore feat/checkout     # brings a worktree back
shed off linear --in codex     # turns a connector off in one app
shed skills excel              # finds a skill of any app, and the file to read
```

Homebrew installs the command for you. With the DMG, turn it on in Settings.

### Skills that do not fill the context

An agent loads the name and description of each skill into every session. With `shed skills`, it looks one up only when a task needs it, whichever app it was installed for. Add this line to your `CLAUDE.md` or `AGENTS.md`:

```md
Before a specialised task that none of your listed skills fits, run `shed skills <two or three words>` and read the file it names.
```

## Private by design

No account, no server, no tracking. Shed goes online to read the stores, look for updates, load logos and install what you pick. It asks about pull requests through your own `gh`.

## Build it yourself

```sh
git clone https://github.com/serhiichyipesh/shed && cd shed
./build.sh        # builds, tests and installs to ~/Applications
```

Plain Swift and SwiftUI. No dependencies and no Xcode project, but you need Xcode 26 or newer. Read [CONTRIBUTING.md](CONTRIBUTING.md) before your first pull request.

## License

[MIT](LICENSE). Logos belong to their owners, and Shed is not connected to any of them. [Where they come from](Icons/LICENSE.txt).
