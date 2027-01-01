<div align="center">

<img src="docs/images/logo.svg" alt="Pinchkin" width="460">

### Your Mac's notch, finally doing something.

Music with moving lyrics, a shelf for files, Claude and ChatGPT, and a dozen live tools.<br>
Native, quiet, open source.

[![Latest version](https://img.shields.io/github/v/release/pinchkin/pinchkin?label=version&color=9E95EE)](https://github.com/pinchkin/pinchkin/releases/latest)
[![Tests](https://img.shields.io/github/actions/workflow/status/pinchkin/pinchkin/tests.yml?branch=main&label=tests)](https://github.com/pinchkin/pinchkin/actions/workflows/tests.yml)
[![MIT licence](https://img.shields.io/badge/licence-MIT-9E95EE)](LICENSE)
![macOS 27](https://img.shields.io/badge/macOS-27%2B-black)

[Install](#install) · [What it does](#what-it-does) · [Privacy](#privacy) · [Contribute](#contribute) · [Discussions](https://github.com/pinchkin/pinchkin/discussions)

<img src="docs/images/stage.avif" alt="The Music Stage on the desktop: the cover on the left, and large words that fly in on the right as they are sung" width="860">

</div>

## Install

```sh
brew install --cask pinchkin/pinchkin/pinchkin
```

You need an Apple silicon Mac with **macOS 27**. On a Mac without a notch, Pinchkin draws a small pill at the top of the screen.

<details>
<summary><b>Other ways to install</b></summary>

**Disk image:** download `Pinchkin-VERSION.dmg` from the [latest release](https://github.com/pinchkin/pinchkin/releases/latest), open it, and drag Pinchkin to Applications.

**npm:** `npx pinchkin@latest install`. It installs the app only if the signature of the release is right.

**From source:** see [CONTRIBUTING.md](CONTRIBUTING.md#build-it).
</details>

### The first start

Pinchkin has no certificate from Apple yet, so macOS stops it the first time:

1. Open Pinchkin. macOS says that it could not check the app. Press **Done**.
2. Go to **System Settings > Privacy & Security**, scroll down, and press **Open Anyway**.

You do this once. If you would rather not, [build it yourself](CONTRIBUTING.md#build-it).

### Update

Press the button under **Settings > Updates**, or run `brew upgrade --cask --greedy pinchkin`.

### Uninstall

```sh
brew uninstall --cask pinchkin           # the app
brew uninstall --zap --cask pinchkin     # its settings and caches too
```

Installed with npm? `npx pinchkin@latest uninstall`. With the disk image? Quit Pinchkin and drag it to the Trash.

If you connected a coding agent under Approvals, press **Disconnect** there first. That takes our entry out of its settings.

## What it does

[Music](#music) · [Files](#files) · [AirDrop](#airdrop) · [Claude, ChatGPT and coding agents](#claude-chatgpt-and-coding-agents) · [Live tools](#live-tools) · [Your day](#your-day)

### Music

<table>
<tr>
<td width="50%"><img src="docs/images/music.webp" alt="The notch with a song, its timeline and the volume"></td>
<td width="50%"><img src="docs/images/player.webp" alt="The small player on the desktop"></td>
</tr>
<tr>
<td><b>In the notch</b><br>Apple Music and Spotify, with cover, timeline, volume and controls. Press the cover to open the player.</td>
<td><b>Small player</b><br>Floats where you put it, and can stay on the lock screen.</td>
</tr>
</table>

**The Music Stage** turns your desktop into the song, as in the film above: words fly in as they are sung, and the light takes its colours from the cover. It also runs on the lock screen. Choose the displays, how strong the light is, and whether cover or lyrics show.

### Files

Drop files, photos, links or text on the notch, and take them out in any app. Transform shows how large the result will be before you start, and never touches your originals, except when you rename them.

<div align="center"><img src="docs/images/files.avif" alt="Three pictures land on the shelf. The Transform window compresses them, and shows convert, resize, remove background, rotate, metadata, PDF, zip and rename" width="640"></div>

| | |
|---|---|
| **Compress** | By quality, or to a size such as "under 10 MB" |
| **Convert** | Pictures to PNG, JPG, TIFF or HEIC, and films to MP4 |
| **Resize** | To 640, 1080, 1600, 2048 or 3840 pixels |
| **Remove background** | Cuts out the subject, on your Mac |
| **Rotate** | Turn and mirror |
| **Remove metadata** | Place, date and camera |
| **Combine into PDF** | Each page as its picture, A4 or US Letter |
| **Zip** | One archive for all |
| **Rename** | Many at once: numbered, replace, or add |
| **Extract text, scan codes** | Reads words and QR codes in pictures |
| **And** | Share, Quick Look, Open With, move, save, undo, and presets of your own |

### AirDrop

What someone sends you arrives in a wave of light and waits in a small tray, ready to drag. Send files the same way: drop them on the AirDrop button in the notch.

<div align="center"><img src="docs/images/airdrop.avif" alt="A wave of light runs over the screen while two pictures arrive by AirDrop, and then lie in the tray" width="760"></div>

### Claude, ChatGPT and coding agents

<table>
<tr>
<td width="50%"><img src="docs/images/chat.webp" alt="A question to Claude in the notch"></td>
<td width="50%"><img src="docs/images/chatgpt.webp" alt="An answer of ChatGPT in the notch"></td>
</tr>
<tr>
<td><b>Claude</b><br>By typing or by voice. It runs through its own app on your Mac, with your own account. No API key.</td>
<td><b>ChatGPT</b><br>The same, one click away. Each keeps its own conversation.</td>
</tr>
<tr>
<td><img src="docs/images/approvals.webp" alt="A coding agent asks in the notch whether it may run a command"></td>
<td><img src="docs/images/limits.webp" alt="How much is left of three plans"></td>
</tr>
<tr>
<td><b>Approvals</b><br>Claude Code, Codex and Antigravity ask in the notch. Allow or deny without leaving what you do.</td>
<td><b>Limits</b><br>How much is left of your Claude, Codex and Antigravity plans, and when they start again.</td>
</tr>
</table>

### Live tools

<table>
<tr>
<td width="50%"><img src="docs/images/tools.webp" alt="All tools side by side in the notch"></td>
<td width="50%"><img src="docs/images/system.webp" alt="Processor, graphics, memory, disk and network"></td>
</tr>
<tr>
<td><b>Everything at a glance</b><br>Each tile opens its tool.</td>
<td><b>System</b><br>Processor, graphics, memory, disk and network.</td>
</tr>
<tr>
<td><img src="docs/images/weather.webp" alt="The weather for the next hours and days"></td>
<td><img src="docs/images/markets.webp" alt="Prices of a share, a currency, gold and Bitcoin"></td>
</tr>
<tr>
<td><b>Weather</b><br>Hours and days for the place you choose. Pin it to the closed notch.</td>
<td><b>Markets</b><br>Shares, currencies, coins and commodities. Pin one to the closed notch.</td>
</tr>
<tr>
<td><img src="docs/images/clipboard.webp" alt="Copied texts, pictures, colours and links"></td>
<td><img src="docs/images/sound.webp" alt="A volume for each app"></td>
</tr>
<tr>
<td><b>Clipboard</b><br>What you copied, one click from being copied again. Kept in memory only, never on disk.</td>
<td><b>App volume</b><br>A volume for each app that plays.</td>
</tr>
<tr>
<td><img src="docs/images/converter.webp" alt="A picture became HEIC and a film became MP4"></td>
<td><img src="docs/images/apps.webp" alt="Favourite apps and a search for all others"></td>
</tr>
<tr>
<td><b>Converter</b><br>Pictures on the shelf to PNG, JPG, TIFF or HEIC and films to MP4 with one click.</td>
<td><b>Quick apps</b><br>Your favourites one click away, and a search for the rest.</td>
</tr>
</table>

### Your day

<table>
<tr>
<td width="50%"><img src="docs/images/notices.webp" alt="A message at the notch"></td>
<td width="50%"><img src="docs/images/calls.webp" alt="Which app is listening, and the next meeting"></td>
</tr>
<tr>
<td><b>Notifications</b><br>Messages, calls and reminders come out of the notch, with their buttons.</td>
<td><b>Calls</b><br>Sees which app uses your microphone. Mute, leave, or join the next meeting.</td>
</tr>
<tr>
<td><img src="docs/images/calendar.webp" alt="The calendar in the notch"></td>
<td><img src="docs/images/prompter.webp" alt="A text that moves along below the camera"></td>
</tr>
<tr>
<td><b>Calendar and battery</b><br>Your day on one line, and what comes next. The battery is always in the corner.</td>
<td><b>Prompter</b><br>Your text runs right below the camera, at your speed. Type it or dictate it.</td>
</tr>
</table>

Also: a pill for Macs without a notch, out of the way in full screen, a shortcut for Claude (Control-Option-C), and VoiceOver everywhere.

### Claude and ChatGPT, and what they cost

| | In the notch | You need |
|---|---|---|
| **ChatGPT** | Any plan, also the free one | The ChatGPT app, signed in |
| **Claude, paid plan** | Yes | Claude Code, signed in |
| **Claude, free plan** | Your question opens in the Claude app | The Claude app |

Questions count against the limits of your own plan. Pinchkin refuses a sign-in that is paid by the question.

## Privacy

No account, no analytics, no server of ours. Music, files, notifications, calendar and your voice stay on your Mac. These are the only connections:

- **lrclib.net** gets the title, artist, album and length of a song, to find its lyrics.
- **Yahoo Finance** and **Open-Meteo**, only after you turn on prices or weather.
- **GitHub**, when you press the button for updates.
- **Claude and ChatGPT**, when you ask them something.

Every permission is optional and only asked for when you turn on what needs it. [SECURITY.md](SECURITY.md) lists them, and the private macOS interfaces that we use.

## Contribute

Ideas, bug reports, design and code are welcome, from a first pull request to a whole new tool.

- [Discussions](https://github.com/pinchkin/pinchkin/discussions) for questions and ideas
- [CONTRIBUTING.md](CONTRIBUTING.md) to build, test and send a change
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for how it is made, and the traps we already fell into

Every contribution comes as a pull request, and needs passing tests, the yes of [our bot](CONTRIBUTING.md#the-bot) and the maintainer's approval before it reaches `main`.

## Licence and thanks

[MIT](LICENSE). Pinchkin includes [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) (BSD 3-Clause), and uses lyrics from [LRCLIB](https://lrclib.net) and weather data from [Open-Meteo](https://open-meteo.com) (CC BY 4.0). The winter scene in the pictures was painted by Frederik Marinus Kruseman (1816 to 1882) and is in the public domain.

Pinchkin is an independent project. Apple, AirDrop, Claude, ChatGPT, Spotify, Yahoo and all other names and logos belong to their owners, who have nothing to do with it. Lyrics belong to their authors.
