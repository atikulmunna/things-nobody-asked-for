<p align="center">
  <img src="docs/icon.png" width="160" alt="JunkDroid icon: a green trash can droid with its lid open and happy eyes, on near-black">
</p>

<h1 align="center">JunkDroid</h1>

<p align="center">A small Mac cleaner with a trash can droid that eats what you pick: caches, leftovers of deleted apps, and apps with everything they left around.</p>

<p align="center">
  <a href="https://github.com/atikulmunna/things-nobody-asked-for/releases/download/junkdroid-v1.0.0/JunkDroid-1.0.0.dmg"><img src="docs/download.png" width="208" alt="Download JunkDroid for Mac"></a>
</p>

<table>
  <tr>
    <td width="50%"><img src="docs/caches.png" alt="Caches: each one with its app, what happens when it's gone, and its size as a green bar. Firefox is open, so it can't be picked"></td>
    <td width="50%"><img src="docs/eating.png" alt="The droid with its lid open while a cache flies in, above a counter that says 54.5 MB, nom nom nom"></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/leftovers.png" alt="Leftovers in yellow: two apps that were probably left behind, and three under Check first with the reason why"></td>
    <td width="50%"><img src="docs/uninstall.png" alt="Uninstall in red: Zed with its logs and preferences ticked, and its settings and data left for you to decide"></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/containers.png" alt="Containers in blue: 3.4 GB of unused build cache, with a note that images, containers and volumes stay"></td>
    <td width="50%"><img src="docs/done.png" alt="The droid jumping in confetti: 93.5 MB in the Trash, with buttons for Undo, Open Trash and Done"></td>
  </tr>
</table>

<p align="center"><sub>The four pages, a cleanup and its happy end. The files are made up.</sub></p>

macOS has no tool of its own for the caches that pile up or the files that stay when you drag an app to the Trash.
JunkDroid finds them, says what each one is, and moves what you pick to the Trash. It's written in Swift and SwiftUI,
true black, and each page has its own color, which the droid wears too.

## What it does

- **Caches**: what apps and developer tools keep to save time, with logs. They're sorted by what happens when they're gone:
  some rebuild by themselves, others have to download again.
- **Leftovers**: files of apps that aren't installed anymore. **Probably left behind** is what's safe to assume. **Check
  first** says why it isn't sure, for example because settings and data are among them.
- **Containers**: the unused build cache of Docker, OrbStack, Rancher Desktop or Colima. The page appears only if you have one
  of them.
- **Uninstall**: pick an app, or drop one on the window, and see every file it would leave. Its caches, logs and preferences are
  ticked. Its settings and data aren't, in case you want them later.
- **Undo**, right after a cleanup, puts everything back where it was.

If something is in use, the row names the app or tool that has it open, and it can't be picked until that has quit.

## How it stays safe

- **Files are never deleted.** They go to the Trash. Emptying it is up to you, and that's what frees the space.
- **The build cache is the one exception.** Docker and the others delete it for good, so JunkDroid asks first. It only talks to
  the one on this Mac, and only about the unused build cache. Images, containers and volumes are never touched.
- **Nothing is picked for you**, except an app's own caches, logs and preferences when you uninstall that app.
- **Personal things are left out.** A cache holding passwords, wallets, edit history, project environments, photos or
  documents isn't listed, and neither is one it can't fully read. Leftovers holding them go under **Check first** and say what
  they hold.
- **Some apps' data is off limits**, installed or not: password managers, wallets, note-taking and mail apps, databases,
  virtual machines and creative tools.
- **Fixed places only.** It can only move things out of known cache, log and app-settings folders, and apps out of
  Applications folders. This is checked again for each item right before it moves.
- **Never touched:** macOS's own files, Apple's apps, Hugging Face models, Python environments, the Android emulator and
  Docker's images. Right-click any item to add it to that list.

### How leftovers are matched

A file counts as a leftover when its bundle ID or folder name belongs to an app that isn't installed. It moves to **Check
first** if it includes a settings or data folder, if it changed in the last two weeks, if macOS won't let JunkDroid look
inside, or if only a plain name was found. Files shared by one developer's apps, folders an installed app still mentions,
plug-ins' files and browser connector files that still work aren't listed.

### What it doesn't do

- Sandboxed apps keep their files in protected folders. Those are looked at only if you turn that on in settings, which needs
  Full Disk Access.
- System-wide files in `/Library` aren't scanned.
- JetBrains caches with Local History in them aren't listed. Use File › Invalidate Caches in the app instead.

## Install

Download `JunkDroid-1.0.0.dmg` from the [1.0.0 release](https://github.com/atikulmunna/things-nobody-asked-for/releases/tag/junkdroid-v1.0.0),
open it and drag JunkDroid into Applications.

The app isn't notarized by Apple, so macOS blocks it the first time you open it: click Done, then open System Settings ›
Privacy & Security and click **Open Anyway** next to JunkDroid. You only need to do this once: JunkDroid updates itself.
Requires macOS 26 Tahoe or newer, on Apple silicon or Intel.

The first time you uninstall an app with it, macOS may ask you to allow JunkDroid under App Management.

## Updates

Once a day, while it's open, JunkDroid looks for a new version and says so at the bottom of the window. To look right away,
choose **Check for Updates…** in the JunkDroid menu. **Install and Reopen** downloads the new version, checks that it's signed
with JunkDroid's own key, and puts it in place of the old one. It never does that during a cleanup or while you can still undo
one. The switch for the daily look is in settings, behind the sliders at the top right.

## Privacy

- What JunkDroid finds on your Mac stays there. There are no analytics, no history and nothing running in the background.
- Looking for updates is the only time it goes online. It reads a small public file on GitHub, and sends nothing about you or
  your Mac. You can turn that off.
- On this Mac it saves the list of things to never touch, your settings, the window's place and when it last looked for updates.

## Build from source

Needs Xcode 26 or newer.

```sh
git clone -b junkdroid https://github.com/atikulmunna/things-nobody-asked-for.git JunkDroid
cd JunkDroid
./build.sh                  # build.noindex/JunkDroid.app
./build.sh install          # copy to /Applications and open
UNIVERSAL=1 ./build.sh      # Apple silicon and Intel
swift test                  # the tests, on made-up files in a temporary folder
Scripts/package.sh          # dist/JunkDroid-<version>.dmg, universal, for sharing
Scripts/release-files.sh    # signs a release, so that installed copies accept it as an update
Scripts/test-update.sh      # updates a real copy from start to finish, with a made-up release
Scripts/make-icon.sh        # redraws the icon from DroidArt.swift
```

For your own version, change `UpdateFeed`, `UpdateFiles` and `UpdateKey` in `Resources/Info.plist`, or remove them, so that it
isn't replaced by this one.

To look around without touching a real file, start it with `JUNKDROID_DEMO=1 build.noindex/JunkDroid.app/Contents/MacOS/JunkDroid`:

| Variable | Effect |
| --- | --- |
| `JUNKDROID_DEMO=1` | Made-up files, a made-up Trash and a made-up Docker |
| `JUNKDROID_DEMO=pick\|clean\|undo\|ask` | Also picks things, cleans them, takes that back, or stops at the question about the build cache |
| `JUNKDROID_DEMO=update\|install` | Also shows a made-up new version, or the question about it |
| `JUNKDROID_PAGE=Caches\|Leftovers\|Containers\|Uninstall` | Opens that page |

`--report` prints what the real app would list and changes nothing. `--report --all-apps` adds what Uninstall would pick for
every app.

## How it works

- One SwiftPM package with no dependencies. `JunkDroidCore` holds the scanning, the matching and the safety rules, without any
  windows, so all of it runs against a made-up home folder in the tests.
- **Every move goes through `Cleaner`**, which asks `SafetyPolicy` about each item right before it moves.
- **The droid** is drawn in code (`DroidArt.swift`), the icon included.
- **Updates** (`Updater.swift`) are named by `updates/junkdroid.json` on the main branch, because the repository's latest release
  may be another app. The checksums of each release are signed with a key that isn't in the repository. On every push GitHub
  updates a real copy of the app from start to finish (`Scripts/test-update.sh`).

## License

MIT. Not affiliated with Apple, Docker, OrbStack or any other app it knows about.
