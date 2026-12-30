<p align="center">
  <img src="docs/icon.png" width="160" alt="Mergrove icon: a green mangrove tree with five roots, on near-black">
</p>

<h1 align="center">Mergrove</h1>

<p align="center">GitHub as a native Mac app: your repositories, reviews and workflow runs, without the clutter.</p>

<p align="center">
  <a href="https://github.com/atikulmunna/things-nobody-asked-for/releases/download/mergrove-v1.5.1/Mergrove-1.5.1.dmg"><img src="docs/download.png" width="208" alt="Download Mergrove for Mac"></a>
</p>

<table>
  <tr>
    <td width="50%"><img src="docs/home.png" alt="Home: eight pinned repositories with the state of their workflows, above what waits for a review, your pull requests, unread notifications and your latest activity"></td>
    <td width="50%"><img src="docs/inbox.png" alt="Inbox: unread notifications at the top, the ones you have read below them, and an issue with its comments open beside them"></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/changes.png" alt="The changes of a pull request: removed lines in red, added lines in green, and colored TypeScript"></td>
    <td width="50%"><img src="docs/run.png" alt="A failed workflow run: its jobs and steps with their times, the files it made, and the log with the failed test in red"></td>
  </tr>
</table>

<p align="center"><sub>Home, the Inbox, a pull request and a failed run. The people and projects are made up.</sub></p>

Pin the repositories you care about and Home shows how the latest workflow run of each is going: which jobs
are done, how long is left, and whether it passed. Everything else is a click away and stays in the app. It's
written in Swift and SwiftUI, dark and quiet, with color only where it tells you something.

## What it does

- **Home**: your pinned repositories, what waits for your review, your open pull requests and unread notifications.
  Below them are the last things you did and your year: the contribution graph, your busiest days and hours, your
  longest streak, your languages and the repositories with most of your commits. Point at a day or an hour to see its
  number.
- **Inbox**: unread notifications at the top, grouped by repository, and the ones you have read below them, with a reader
  beside the list. Opening one marks it as read on GitHub too.
- **Repositories** and **Shared**: your own repositories, all of them or only the private or forked ones, and other
  people's that you have access to. The mark in front of a name says whose it is: a dot for yours, a ring for shared
  with you, a fork for a copy of yours. Its color says what kind: teal for public, amber for private, blue for shared and
  pink for a fork. Repositories of an organization have a small building behind their name. If a team shares a normal
  account, right-click it in Shared to mark it as an organization. Behind that you see how many stars it has.
- **Your part** in shared repositories: your commits, pull requests, and lines added and removed. On the list for each
  of them, and week by week on the repository's own page.
- **Inside a repository**: the readme, pull requests, issues, workflow runs, code, releases and people. The button at
  the right end of the tabs switches the readme and the code to another branch. Beside the readme are the latest
  release, who works on it, and its languages.
- **Releases** with their notes and files, which you can save to your Mac.
- **People**: what everyone contributed, as a graph of commits, lines added or lines removed over a month, a year or all
  the time. Click somebody for their own graph and their latest commits. If you manage a repository you can also see
  who has access, invite somebody and remove them again.
- **Readmes and comments** are drawn natively, with tables, task lists, moving images, parts that fold and Mermaid
  diagrams.
- **Code** is colored for about 35 languages, in files, diffs and code blocks. Make it bigger or smaller with ⌘+ and ⌘−.
  Two buttons above a file copy all of it or save it to your Mac.

### Pins

The ring beside a name has one piece per job and fills as the steps finish. The time left is worked out from how
long that workflow usually takes. A failed run on the main branch stays visible until a newer run fixes it.

Click **Edit** (⌘E) to drag pins into order or unpin them.

### Workflow runs

Jobs and steps with their times, the log of each finished job, and the files the run produced, which you
can save to your Mac. Click a step to see only what that one printed. If something failed, **run the failed
jobs again** from here.

To hear about runs while you're in another app, turn on **Tell Me When Runs Finish** in the Mergrove menu and click
**Allow** when macOS asks. It covers your pinned repositories and works while Mergrove is open, also when it's
minimized. Closing its window quits it.

### Pull requests and issues

The conversation, commits, changes and checks of a pull request, with where its reviews stand and whether
it can be merged. You can **comment, merge, close and reopen**.

### Updates

Once a day Mergrove looks for a new version and says so at the bottom of the window. To look right away, choose **Check for
Updates…** in the Mergrove menu. **Install and Reopen** downloads the new version, checks that it's signed with Mergrove's own
key, and puts it in place of the old one. **Check for Updates Automatically** in the same menu turns the daily look off.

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
| ⌘+ ⌘− ⌘0 | Bigger, smaller and normal code |
| ↑ ↓ | Next and previous notification in the Inbox |
| ⌘↩ | Post the comment you're writing |

## Install

Download `Mergrove-1.5.1.dmg` from the [1.5.1 release](https://github.com/atikulmunna/things-nobody-asked-for/releases/tag/mergrove-v1.5.1),
open it and drag Mergrove into Applications.

The app isn't notarized by Apple, so macOS blocks it the first time you open it: click Done, then
open System Settings › Privacy & Security and click **Open Anyway** next to Mergrove. You only need to
do this once: from 1.5.0 on, Mergrove updates itself. Requires macOS 26 Tahoe or newer, on Apple silicon or Intel.

Then sign in, either way:

- **Sign in with GitHub**: Mergrove shows a short code, you enter it on GitHub and approve.
- **Use GitHub's command line tool**, if you have [`gh`](https://cli.github.com) and are signed in to it.

If an organization's repositories are missing, it may have to approve Mergrove first: that's a setting on GitHub.

## Privacy

- Mergrove talks to GitHub directly. It has no server of its own, no analytics and no tracking.
  Pictures hosted anywhere else load only when you click them.
- Your login is sent only to GitHub. Signing in with the button keeps it in your Mac's Keychain; with
  `gh` it's read from the tool and never saved.
- For the hours you code at, only the 24 numbers are saved on your Mac. Signing out deletes them.
- GitHub has no narrower permission for private repositories, so signing in asks for access to your
  repositories, workflows and organization membership. It also asks to read your profile, because GitHub
  leaves private work out of your year without that. Mergrove changes only what you tell it to:
  marking notifications as read, comments, merging, closing, reopening, running failed jobs again, and inviting and
  removing collaborators. Merging, closing, removing somebody and marking everything as read ask first.
- Alerts about finished runs are off until you turn them on. An alert holds the repository, the workflow's name
  and the result. macOS may show it on the lock screen, and keeps it in Notification Center until you clear it,
  turn alerts off or sign out.
- To look for a new version, Mergrove reads a small public file on GitHub once a day, without your login and without
  sending anything about you. You can turn that off in the Mergrove menu.
- Your pins, the size of code, whether alerts are on and when it last looked for updates are saved on this Mac. What you read isn't.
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
Scripts/test.sh             # the tests, with Xcode's toolchain
Scripts/release-files.sh    # signs a release, so that installed copies accept it as an update
```

`GitHubClientID` in `Resources/Info.plist` is the public ID of Mergrove's sign-in on GitHub, not a secret. For
your own version, register an OAuth app with Device Flow turned on and use its ID. Also change `UpdateFeed`, `UpdateFiles` and
`UpdateKey` there, or remove them, so that your version isn't replaced by this one.

Debug switches (environment variables), e.g. `MERGROVE_DEMO=1 build.noindex/Mergrove.app/Contents/MacOS/Mergrove`:

| Variable | Effect |
| --- | --- |
| `MERGROVE_DEMO=1` | Made-up people and projects to look around in, without signing in |
| `MERGROVE_PAGE=home\|inbox\|repos\|shared` | Opens that page |
| `MERGROVE_OPEN=<github link>` | Opens a repository, pull request, issue, run or file |
| `MERGROVE_PINS=owner/a,owner/b` | Shows these pins without saving them |
| `MERGROVE_EDIT=1` | Starts with the pins being edited |
| `MERGROVE_GH=/usr/bin/false` | Acts as if `gh` were signed out |
| `MERGROVE_UPDATE=1` | Installs a new version without asking, if there is one |

## How it works

- One SwiftPM package with no dependencies. GitHub's GraphQL and REST APIs fill the pages; what's on
  screen appears from memory at once and refreshes behind it.
- Everything Mergrove can change on GitHub is one list, `Change` in `Changes.swift`. The client sends those
  requests and nothing else, once each.
- **Code colors** come from a small scanner written for the app (`Syntax.swift`, `Languages.swift`), so nothing is
  loaded from the web.
- **Updates** (`Updater.swift`) are named by `updates/mergrove.json` on the main branch, because the repository's latest release
  may be another app. The checksums of each release are signed with a key that isn't in the repository. On every push GitHub
  updates a real copy of the app from start to finish (`Scripts/test-update.sh`).
- **Mermaid diagrams** are drawn by a copy of Mermaid inside the app, in a hidden page that has no network access.

## License

MIT. Not affiliated with GitHub or Apple. [Mermaid](https://github.com/mermaid-js/mermaid) is MIT
(`Resources/mermaid.LICENSE.txt`).
