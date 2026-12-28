<p align="center">
  <img src="docs/icon.png" width="160" alt="macToys icon">
</p>

<h1 align="center">macToys</h1>

<p align="center">Small tools that make the Mac work the way I want, in one menu bar app, like PowerToys on Windows.</p>

<p align="center">
  <a href="https://github.com/atikulmunna/things-nobody-asked-for/releases/download/mactoys-v1.0.10/macToys-1.0.10.dmg"><img src="docs/download.png" width="208" alt="Download macToys for Mac"></a>
</p>

<p align="center">
  <img src="docs/settings-general.png" width="760" alt="macToys Settings: the General page, with Clipboard History, Glass Notch, Always on Top, Glass Ring and Xcode Terminal, each with an on/off switch">
</p>

macToys started as four separate apps (GlassClip, GlassNotch, GlassPin and GlassTerm). Now they're
one app, joined by Glass Ring, with one menu bar icon and one Settings window, where each tool can
be switched on or off on its own.

| Tool | What it does | Shortcut |
| --- | --- | --- |
| [**Clipboard History**](#clipboard-history) | Everything you copy, a shortcut away, plus emoji and screenshots ready to paste. Like Windows' Win+V | ⌃⌥V, emoji ⌃⌥E |
| [**Glass Notch**](#glass-notch) | A Liquid Glass notch: now playing, calls, clipboard, Claude Code and Codex activity and screenshots, plus a stats widget on the desktop | hover the notch |
| [**Always on Top**](#always-on-top) | Keep any window in front of all the others, with a coloured border around it. Like PowerToys' Always on Top | ⌃⌥T |
| [**Glass Ring**](#glass-ring) | Rest the pointer on the edge of the screen for a glass ring of your apps and folders, with quick actions such as Lock Screen and Eject inside | the screen edge |
| [**Xcode Terminal**](#xcode-terminal) | A terminal docked to Xcode's window, like VS Code's, one set of tabs per project | ⌃` |

## Using it

- **The menu bar icon** (a 2×2 grid) has a submenu for each tool that's on, with its actions, plus
  Settings and Quit.
- **Settings** has a General page (every tool with its switch, open at login, permissions) and a
  page for each tool. Switching a tool off stops it completely: its shortcuts, windows and
  background work.
- macToys opens at login from the first launch, as PowerToys does. General turns that off.

## Clipboard History

<img src="docs/clipboard-history.png" width="300" align="right" alt="Clipboard History panel: a screenshot just taken on top, then a message, a note and a link, each with the app it came from and how long ago">

Press **⌃⌥V** in any app. A glass panel opens next to your text cursor with everything you've
copied. Click an item, or move with ↑↓ and press ↩, and it's pasted where you were typing.

- Text, rich text, images and files, newest first. Copying the same thing again moves it to the top.
- **Pin** items (⌘P) to keep them through Clear History, the history limit and restarts.
- As on Windows, history is cleared when the Mac restarts; pinned items stay. Settings can keep it
  instead. Quitting or updating macToys keeps it.
- Glass Notch's clipboard shows this same history: deleting or clearing in either place is the same list.
- **Search** by typing as soon as the panel opens. **⇧↩** pastes without formatting, **⌘1–⌘9**
  pastes the first nine items, **⌘⌫** deletes one.
- **Emoji** (⌃⌥E, or ⇥ in the panel): search by name or keyword, browse by category with recent ones
  first, pick a skin tone. Emoji are typed straight into the app, so your clipboard is left alone.
- **Screenshots**, as on Windows: every screenshot is still saved and is also copied, ready to
  paste. Its file path goes into the history too, just under the picture (Settings can turn that off). macOS writes a screenshot only once its floating thumbnail goes away, so Settings can turn
  the thumbnail off.
- Passwords are never recorded (password managers mark them as secret), though ⌘V still pastes them. History stays on this Mac.

<br clear="right">

## Glass Notch

<p align="center">
  <img src="docs/glass-notch.gif" width="760" alt="Glass Notch: now playing with the water-drop play/pause and the wave seek bar, clipboard history, Claude Code activity, and screenshots with Capture Area and Capture Text, on glass that moves like water">
</p>

Liquid Glass that springs out of the hardware notch when you hover it. Three looks: Waterdrop
(lensing glass over as much frost as you like, or none), Frosted and Clear. Waterdrop moves like the
water it looks like: it sags as it opens, sloshes when you swipe, and shivers when the pause drop
lands on the cover.

- **Now playing** for any app, browsers included: artwork, controls and a seek bar that flows like a
  sound wave while music plays. Click the cover to play or pause (a Liquid Glass button shows on it),
  ⟲15 and 15⟳ jump 15 seconds, and the app badge on the cover opens the player. While audio plays,
  the closed notch shows the artwork and an equalizer.
- **Several apps playing?** Swipe the notch sideways with two fingers (or click the dots) to switch
  between them. The closed notch shows the one you can hear. macOS lets macToys pause only the app
  that started playing last, so the others get a silence button instead: it cuts that app's sound
  until you tap it again, while the app itself keeps playing.
- Firefox shares a video's length only after it's paused or resumed, so Glass Notch pauses and
  resumes it once when a video starts (about 0.15 s) and the seek bar shows right away. Settings ›
  Glass Notch turns this off.
- **Calls** in WhatsApp, FaceTime, Zoom, Teams, Slack, Discord, Telegram, Meet and others: the app's
  icon and a call timer in the notch, plus mute and end call.
- **Clipboard**: Clipboard History's items as glass cards (or a short list of its own while Clipboard
  History is off). Click one to paste it where you're typing; clearing here clears Clipboard History too.
- **Claude Code**: what each session is doing (thinking, editing, running, reading, searching), its
  steps and files edited, a little pixel character in the notch while it works, and your 5-hour and
  weekly usage limits.
- **Codex** too: swipe sideways with two fingers on that page to switch between Claude Code and Codex
  (the CLI or Codex Desktop). The tab shows whose page you're on, and Codex's page has its own 5-hour
  and weekly limits.
- **Screenshots**: your latest ones to open, copy, drag or trash, plus Capture Area and Capture Text
  (the text in an area is recognized on the Mac and copied, in the languages macOS can read; Bangla
  isn't one of them yet).
- **Stats widget** on the desktop, under your windows on every Space: CPU and GPU temperature,
  memory and disk space. Desktop icons that land under it are moved to the next free spot.
- Hides its live activities in fullscreen and brings them back when the pointer moves toward the notch.

## Always on Top

<img src="docs/settings-always-on-top.png" width="480" align="right" alt="Always on Top settings: a border preview, colour swatches, thickness and opacity sliders">

Press **⌃⌥T** in any window to pin it above every other window. Press it again in that window to
unpin it. Pin as many as you like.

- A border around each pinned window, styled in Settings: **colour** (your accent colour, ten
  presets or any colour), **thickness** (1–20 pt), **opacity**, and **rounded or square corners**.
  It matches the window's own corner radius and follows it as it moves and resizes.
- macOS doesn't let one app lift another app's window above the rest. So while you work in other
  apps, macToys covers the pinned window with a live view of it. **Click** it to use the real window,
  **scroll** it without clicking, or **drag** its title bar to move it.
- **On every Space, over full-screen apps too**: switch Spaces or go into a full-screen app and the
  pinned window comes with you. Click it to go back to it. Settings can turn this off.
- A sound on pin and unpin (can be turned off). Pinned windows are listed in the menu; click one to unpin it.

<br clear="right">

## Glass Ring

<img src="docs/glass-ring.png" width="300" align="right" alt="Glass Ring open on the right edge of the screen: pinned apps and folders around a glass ring, Music swelling under the pointer with its name beside it, and quick actions on the inner wheel">

Rest the pointer on the right edge of the screen and a half ring of glass opens there, like a Dock
that comes out of the edge only when you want it.

- **The outer ring** holds your apps, folders and files, folders in their Finder colours and symbols.
  Click one to open it (a running app comes to the front). With more than seven, scroll or drag to
  spin the ring.
- **Pin** by dragging apps, folders or files from Finder to the edge: the ring opens to catch them.
  **Drag a pin off** to remove it, with a few seconds to undo. Settings lists the pins too.
- **Rearrange** by holding a pin or a quick action for a moment, then dragging it: the others make
  room, and it lands where you let go. Pins go in any order, apps and folders mixed.
- **The inner wheel** holds up to five quick actions: Screenshot, Keyboard Light (scroll over it to
  set the brightness), Quit Background Apps, Eject Drives, Lock Screen, Empty Trash, Mute Microphone
  and Mute Sound. Quit Background Apps and Empty Trash ask before they do anything; the app in
  front, Finder and menu bar apps are never quit.
- **Glass**: like the Dock (softens what's behind it), Waterdrop (a clear, glossy lens that bends
  it), Frosted (a milky pane) or Clear (sharp, with a bright edge), three levels of frost, light or
  dark, or no outer ring at all so the pins float on the screen.
- **Edge**: right or left, how long the edge is, how it looks while closed (hidden, faint or
  visible), how soon it opens, and haptic feedback on a Force Touch trackpad.
- In full screen (an app or a video), the edge stays out of sight; resting the pointer there still
  opens the ring.

<br clear="right">

<p align="center">
  <img src="docs/settings-glass-ring.png" width="560" alt="Glass Ring settings: the quick actions for the inner wheel, each with a switch, and the glass style, frost and appearance">
</p>

## Xcode Terminal

Press **⌃`** in Xcode and a real terminal slides up along the bottom of the Xcode window, already
in your project's folder. Xcode has no integrated terminal and no plugin API for panels, so this is
a panel docked to Xcode's front window that follows it as you move or resize it, and shows only
while Xcode is in front.

| Key | What it does |
| --- | --- |
| ⌃` | Show and focus the terminal; press again to hide it |
| ⌃⇧` | New terminal |
| ⌘T / ⌘W / ⌘K | New tab / close tab / clear |
| ⌘B ⌘R ⌘U ⌘. ⇧⌘K | Passed on to Xcode (build, run, test, stop, clean) while you type in the terminal |

- Each project gets its own terminals, and shells keep running when you hide the panel or switch apps.
- It uses your Xcode theme's colours and console font, in light and dark mode.
- Dock it at the bottom, top, left or right of the Xcode window, and resize or maximise it.
- The ⌃` shortcuts work only while Xcode is in front, so ⌃` still reaches VS Code and other apps.

## Permissions and privacy

macToys asks for what the tools need in System Settings › Privacy & Security. Settings has an
**Allow…** button for each.

- **Device Control and Data Access** (older macOS versions call it Accessibility): pasting from
  Clipboard History and Glass Notch, pinning windows, ending calls.
- **Screen & System Audio Recording**: Always on Top's live view, and Glass Notch's Capture Area and
  Capture Text. The live view is drawn on screen only, never recorded or saved.
- Asked when first needed: **audio** access if macOS wants it for silencing an app (nothing is recorded
  or listened to), the **Desktop** folder (screenshots), and **Automation** for Xcode (Xcode
  Terminal) and Finder (the stats widget moving desktop icons, and Glass Ring's Empty Trash).

Glass Ring follows only where the pointer is, which needs no permission: no clicks or keys are
recorded. macToys collects nothing. Its only connection is the daily update check, which reads a small
file from GitHub and sends nothing about you or your Mac (switch it off in Settings › General). Clipboard history stays on this Mac in
`~/Library/Application Support/macToys`. **Claude usage limits** are optional: "Connect" sets a small
status line script in Claude Code's settings (backed up first) that hands the 5-hour and weekly
numbers to Glass Notch. No credentials are read.

## Install

Download `macToys-1.0.10.dmg` from the [latest release](https://github.com/atikulmunna/things-nobody-asked-for/releases/tag/mactoys-v1.0.10),
open it and drag macToys into Applications.

The app isn't notarized by Apple, so macOS blocks it the first time you open it: click Done, then
open System Settings › Privacy & Security and click **Open Anyway** next to macToys. You only need to
do this once. Requires macOS 26 Tahoe or newer.

**Updates:** macToys looks for a new release once a day and tells you in Notification Center when
there is one (or choose **Check for Updates…** in its menu bar menu). **Install** downloads it, checks
that it's signed with macToys' release key and matches its checksum, swaps it in and reopens macToys,
with your settings and permissions kept. Settings › General › Updates turns the daily check off.

Or build it yourself (needs Xcode 26 or newer):

```sh
git clone -b mactoys https://github.com/atikulmunna/things-nobody-asked-for.git macToys
cd macToys
./build.sh install    # builds and installs macToys.app into /Applications
```

The build is signed ad hoc with its bundle ID as the designated requirement, so permissions stay
granted across rebuilds.

Coming from the standalone apps? On first launch each tool copies its settings from the old app, and
Clipboard History copies its history. Quit the old apps (or move them to the Trash): they'd compete
with macToys for the same shortcuts and the notch.

## How it works

- One SwiftPM package. Each tool is its own module (`ClipboardTool`, `NotchTool`, `PinTool`,
  `RingTool`, `TerminalTool`), so their internal names never collide. `MacToysKit` holds the `Tool` protocol
  (start, stop, menu items, settings page), each tool's own defaults suite and shared permission
  checks. The `macToys` target is the app: the menu bar icon, the Settings window and the main menu.
- Shortcuts are Carbon hot keys, which need no permission. All the tools share one process, so each
  hot key handler checks its own signature and passes the others on.
- **Always on Top's live view** captures the part of the display around the window with every other
  app left out, using ScreenCaptureKit. Capturing the window on its own would make macOS put a
  recording badge where its traffic lights are. That capture is opaque, so the view is cut to the
  window's shape (edges and corner radius), measured from the first frame. ScreenCaptureKit sees
  nothing on other Spaces, so while the window is on another Space the view is fed by the older
  `CGWindowListCreateImage`, 12 times a second.
- **Glass Notch**'s now playing comes from [MediaRemoteAdapter](https://github.com/ungive/mediaremote-adapter),
  since MediaRemote is restricted for apps on recent macOS. It follows only macOS's current player, so
  a second helper (`Helpers/MediaRemotePlayers.m`) lists them all. Commands can't be aimed at the
  others: macOS drops the target unless the sender has an Apple-only entitlement. Silencing uses a
  muted Core Audio process tap, whose audio is never read. Calls come from Core Audio (which app is
  using the microphone), Claude Code activity from the session transcripts in `~/.claude*/projects`, Codex activity from its
  session files in `~/.codex/sessions`,
  and temperatures from the SMC, as macmon and Stats read them.
- **Glass Ring**'s glass is drawn by Metal shaders (the lens bend, frost, light and outline) into
  IOSurfaces that Core Animation layers show directly, over a backdrop of what's behind the ring.
  The animation clock stops as soon as the ring is closed and still.
- **Xcode Terminal** is [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) running your login
  shell. It asks Xcode through Apple events which project each window shows.

## Build from source

```sh
./build.sh                            # build.noindex/macToys.app
./build.sh install                    # copy to /Applications and relaunch
UNIVERSAL=1 ./build.sh                # Apple silicon and Intel
Scripts/package.sh                    # dist/macToys-<version>.dmg, universal, for sharing
Scripts/release-files.sh <dmg> <name> "<notes>"   # SHA256SUMS(.sig) and mactoys.json for a release
swift Scripts/make-icons.swift        # redraw the app and tool icons
swift Scripts/make-emoji.swift        # rebuild Resources/emoji.json from the latest Unicode data
```

Debug switches (environment variables), e.g.
`open -g --env MACTOYS_TOOLS=pin --env GLASSPIN_TRACE=1 --stderr /tmp/mt.log /Applications/macToys.app`:

| Variable | Effect |
| --- | --- |
| `MACTOYS_TOOLS=clipboard,notch,pin,ring,terminal` | Starts only these tools; saved choices are untouched |
| `MACTOYS_SETTINGS=general\|clipboard\|notch\|pin\|ring\|terminal` | Opens Settings on that page at launch |
| `MACTOYS_NAVIGATE=<tool>`, `MACTOYS_CLICK=x,y`, `MACTOYS_TIMING=1` | Switch page, click Settings, or log timings, for testing Settings |
| `MACTOYS_SCREENSHOT=1` | With `MACTOYS_SETTINGS`, brings Settings to the front, so screenshots show it active |
| `MACTOYS_APPEARANCE=light\|dark` | Forces an appearance |
| `MACTOYS_UPDATE_FEED=<url>`, `MACTOYS_UPDATE_INSTALL=1` | Check that manifest (its files next to it) 2 s after launch, without notifications; install what it finds |
| `GLASSCLIP_DEMO=1`, `GLASSCLIP_OPEN=1\|emoji`, `GLASSCLIP_DEMO_SCREENSHOT=<png>` | Sample clipboard history; open the panel at launch; use a picture as the sample screenshot |
| `GLASSNOTCH_PIN=expanded`, `GLASSNOTCH_TAB=media\|clipboard\|agents\|screenshots`, `GLASSNOTCH_AGENT=codex`, `GLASSNOTCH_DEMO=1\|tour` | Freeze the notch open on a page (the agents page on Codex); demo loops |
| `GLASSNOTCH_DROP_DURATION=1`, `GLASSNOTCH_SHOW_ACTIONS=1` | Act like a player that never streams its length; show the cover's play/pause without hovering |
| `GLASSNOTCH_TRACE=1`, `GLASSNOTCH_IGNORE_FULLSCREEN=1` | Log calls, players, silencing, the stats widget pausing and now playing, and accept test commands (`listenForTestCommands`); keep live activities in the notch in full screen |
| `GLASSPIN_PIN=<window id>`, `GLASSPIN_TRACE=1` | Pin a window at launch; log pins and capture |
| `GLASSRING_PREVIEW=<image>`, `GLASSRING_SELFTEST=1` | Show the ring over a picture with throwaway settings, never opening anything; run through opening, spinning, clicking and pinning, then quit. More switches in `Sources/RingTool/Preview.swift` |
| `GLASSTERM_OPEN=1`, `GLASSTERM_TYPE="ls"`, `GLASSTERM_TRACE=1` | Open the terminal on Xcode at launch and type a command |

## License

MIT. Not affiliated with Apple, Microsoft or Anthropic. MediaRemoteAdapter is BSD 3-Clause
(`Vendor/mediaremote-adapter/LICENSE`); SwiftTerm is MIT.
