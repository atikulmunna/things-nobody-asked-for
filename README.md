<p align="center">
  <img src="docs/icon.png" width="160" alt="Mergrove icon: a green git branch on black">
</p>

<h1 align="center">Mergrove</h1>

<p align="center">GitHub as a native Mac app: your repositories, reviews and workflow runs, without the clutter.</p>

<p align="center">
  <a href="https://github.com/atikulmunna/things-nobody-asked-for/releases/download/mergrove-v1.0.1/Mergrove-1.0.1.dmg"><img src="docs/download.png" width="208" alt="Download Mergrove for Mac"></a>
</p>

<p align="center">
  <img src="docs/home.png" width="760" alt="Mergrove's Home: six pinned repositories as colored cards, two of them with a workflow running and the time left, one failed, above your pull requests and unread notifications">
</p>

Pin the repositories you care about and each one becomes a card that shows how its latest workflow run
is going: which jobs are done, how long is left, and whether it passed. Everything else is a click
away and stays in the app. It's written in Swift and SwiftUI, on true black with Liquid Glass.

## What it does

- **Home**: your pinned repositories, your open pull requests and your unread notifications.
- **Inbox**: notifications grouped by repository, with a reader beside the list.
- **Repositories** and **Shared**: your own repositories, and other people's that you have access to. The mark
  in front of a name says whose it is: a dot for yours, a ring for shared with you, a fork for a copy of yours.
- **Inside a repository**: the readme, pull requests, issues, workflow runs and code. The button at the right end
  of the tabs switches the readme and the code to another branch.
- **Readmes and comments** are drawn natively, with tables, task lists, images and Mermaid diagrams.
- **Code** is colored for about 35 languages, in files, diffs and code blocks.

### Pinned cards

The ring has one piece per job and fills as the steps finish. The time left is worked out from how long
that workflow usually takes. A failed run on the main branch stays visible until a newer run fixes it.

<p align="center">
  <img src="docs/edit-pins.png" width="760" alt="Editing pins: each card has a cross to unpin it, a row of ten colors sits under the chosen card, and an outlined card adds a repository">
</p>

Click **Edit** (⌘E) to drag cards into order, give each one a color, or unpin it.

### Workflow runs

<p align="center">
  <img src="docs/run.png" width="760" alt="A finished workflow run: its job and steps with their times on the left, the file it produced at the bottom, and the log on the right">
</p>

Jobs and steps with their times, the log of each finished job, and the files the run produced, which you
can save to your Mac. If something failed, **run the failed jobs again** from here.

To hear about runs while you're in another app, turn on **Tell Me When Runs Finish** in the Mergrove menu. It covers
your pinned repositories and works while Mergrove is open, also when it's minimized. Closing its window quits it.

### Pull requests and issues

<p align="center">
  <img src="docs/changes.png" width="760" alt="The Changes tab of a pull request: a diff with added lines in green, removed lines in red and colored Python code">
</p>

The conversation, commits, changes and checks of a pull request, with where its reviews stand and whether
it can be merged. You can **comment, merge, close and reopen**.

### What it doesn't do

Opening new issues and pull requests, writing code reviews, editing files and repository settings are still
the website's job. The arrow at the top right opens the page you're on in your browser.

## Shortcuts

| Key | What it does |
| --- | --- |
| ⌘1 to ⌘4 | Home, Inbox, Repositories, Shared |
| ⌘[ | Back |
| ⌘R | Refresh |
| ⌘E | Edit pins |
| ↑ ↓ | Next and previous notification in the Inbox |
| ⌘↩ | Post the comment you're writing |

## Install

Download `Mergrove-1.0.1.dmg` from the [1.0.1 release](https://github.com/atikulmunna/things-nobody-asked-for/releases/tag/mergrove-v1.0.1),
open it and drag Mergrove into Applications.

The app isn't notarized by Apple, so macOS blocks it the first time you open it: click Done, then
open System Settings › Privacy & Security and click **Open Anyway** next to Mergrove. You only need to
do this once. Requires macOS 26 Tahoe or newer, on Apple silicon or Intel.

Then sign in, either way:

- **Sign in with GitHub**: Mergrove shows a short code, you enter it on GitHub and approve.
- **Use GitHub's command line tool**, if you have [`gh`](https://cli.github.com) and are signed in to it.

If an organization's repositories are missing, it may have to approve Mergrove first: that's a setting on GitHub.

## Privacy

- Mergrove talks to GitHub directly. It has no server of its own, no analytics and no tracking.
  Pictures hosted anywhere else load only when you click them.
- Your login is sent only to GitHub. Signing in with the button keeps it in your Mac's Keychain; with
  `gh` it's read from the tool and never saved.
- GitHub has no narrower permission for private repositories, so signing in asks for access to your
  repositories, workflows and organization membership. Mergrove changes only what you tell it to:
  marking notifications as read, comments, merging, closing, reopening and running failed jobs again.
  Merging, closing and marking everything as read ask first.
- Alerts about finished runs are off until you turn them on. An alert holds the repository, the workflow's name
  and the result. macOS may show it on the lock screen, and keeps it in Notification Center until you clear it,
  turn alerts off or sign out.
- Pins and colors are saved on this Mac. What you read isn't.
- After an update, macOS may ask whether Mergrove can use its saved login, because the app isn't signed with an
  Apple developer account. Choose **Always Allow**.

## Build from source

Needs Xcode 26 or newer.

```sh
git clone -b mergrove https://github.com/atikulmunna/things-nobody-asked-for.git Mergrove
cd Mergrove
./build.sh                  # build.noindex/Mergrove.app
./build.sh install          # copy to /Applications
UNIVERSAL=1 ./build.sh      # Apple silicon and Intel
Scripts/package.sh          # dist/Mergrove-<version>.dmg, universal, for sharing
swift test                  # the tests, with Xcode's toolchain
```

`GitHubClientID` in `Resources/Info.plist` is the public ID of Mergrove's sign-in on GitHub, not a secret. For
your own version, register an OAuth app with Device Flow turned on and use its ID.

Debug switches (environment variables), e.g. `MERGROVE_DEMO=1 build.noindex/Mergrove.app/Contents/MacOS/Mergrove`:

| Variable | Effect |
| --- | --- |
| `MERGROVE_DEMO=1` | Made-up repositories and runs, without signing in |
| `MERGROVE_PAGE=home\|inbox\|repos\|shared` | Opens that page |
| `MERGROVE_OPEN=<github link>` | Opens a repository, pull request, issue, run or file |
| `MERGROVE_PINS=owner/a,owner/b` | Shows these pins without saving them |
| `MERGROVE_EDIT=1` | Starts with the pins being edited |
| `MERGROVE_GH=/usr/bin/false` | Acts as if `gh` were signed out |

## How it works

- One SwiftPM package with no dependencies. GitHub's GraphQL and REST APIs fill the pages; what's on
  screen appears from memory at once and refreshes behind it.
- Everything Mergrove can change on GitHub is one list, `Change` in `Changes.swift`. The client sends those
  requests and nothing else, once each.
- **Code colors** come from a small scanner written for the app (`Syntax.swift`, `Languages.swift`), so nothing is
  loaded from the web.
- **Mermaid diagrams** are drawn by a copy of Mermaid inside the app, in a hidden page that has no network access.

## License

MIT. Not affiliated with GitHub or Apple. [Mermaid](https://github.com/mermaid-js/mermaid) is MIT
(`Resources/mermaid.LICENSE.txt`).
