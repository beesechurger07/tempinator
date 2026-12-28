<img src="docs/icon.png" width="128" alt="Tempinator icon">

# Tempinator

A lightweight native macOS system monitor and honest cache cleaner with a CRT terminal look. Zero background daemons, zero subscriptions, 0 MB RAM when closed.

## Why

Most Mac "cleaner" apps run heavy background agents, charge subscriptions, and push fake "free up RAM" buttons or blindly wipe active caches (which actually slows your Mac down).

Tempinator only runs while its window is open. Close the window and it exits completely. It shows real macOS telemetry and only pre-selects genuinely safe junk. Everything it removes goes to your Trash so you can put it back anytime, except official `brew cleanup` and `uv cache clean` runs.

## What it does

### 01::MONITOR (System Monitor)
- **RAM & Swap:** real Mach VM stats (used, compressed, wired, swap, `memory_pressure` free %)
- **APFS SSD:** immediately free space, APFS purgeable space, local Time Machine snapshot count, Trash shortcut
- **Battery (IOKit):** charge state, cycle count, and health % (`NominalChargeCapacity / DesignCapacity`)
- **User LaunchAgents:** auto-discovers plists in `~/Library/LaunchAgents` and shows live PIDs
- **Top Memory Consumers:** grouped by app with a `[KILL]` button (protected system apps locked)

### 02::PURGE (Cleaner)
Every category expands down to individual files and folders with `[FINDER]` reveal and per-item checkboxes.

- **Safe by default (pre-checked):**
  - Orphaned `SwiftUI.filePromises-*` drag-and-drop temp files older than 7 days
  - Stale `*-updater` download caches
  - Package and dev caches (`Homebrew`, `uv`, `npm`, `Bun`, `pip`, `Cargo`)
  - Old logs and crash reports in `~/Library/Logs` older than 14 days
  - Bloated Notion offline cache (`Service Worker` + `Cache`, only when Notion is closed; keeps login)
  - `Xcode DerivedData`
- **Optional (unchecked by default, manual opt-in):**
  - Old `.dmg` and `.pkg` installers in `~/Downloads` (> 7 days)
  - Spotify cache
  - Chrome and Firefox caches (cache only; passwords, cookies, and history stay untouched)
  - Orphaned `~/Library/Application Support` folders (>= 10 MB with no matching installed app)

Speaks English, and German automatically if macOS is set to German. Also supports `--cli` for a quick terminal snapshot.

## Install

Build it from source. Requires macOS 14+ and Xcode (or Swift 5.9+ toolchain).

```bash
git clone https://github.com/beesechurger07/tempinator.git
cd tempinator
./build.sh
cp -R .build/Tempinator.app /Applications/
open /Applications/Tempinator.app
```

Quick CLI report without opening the window:

```bash
/Applications/Tempinator.app/Contents/MacOS/Tempinator --cli
```

## License

MIT
