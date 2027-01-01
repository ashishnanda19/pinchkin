<div align="center">

<img src="docs/images/logo.svg" alt="Pinchkin" width="460">

### Your Mac's notch, finally doing something.

Music with moving lyrics, a shelf for files, Claude and ChatGPT, and a dozen live tools.<br>
Native, quiet, open source.

[![Latest version](https://img.shields.io/github/v/release/ashishnanda19/pinchkin?label=version&color=9E95EE)](https://github.com/ashishnanda19/pinchkin/releases/latest)
[![Tests](https://img.shields.io/github/actions/workflow/status/ashishnanda19/pinchkin/tests.yml?branch=main&label=tests)](https://github.com/ashishnanda19/pinchkin/actions/workflows/tests.yml)
[![MIT licence](https://img.shields.io/badge/licence-MIT-9E95EE)](LICENSE)
![macOS 27](https://img.shields.io/badge/macOS-27%2B-black)

[Install](#install) · [What it does](#what-it-does) · [Privacy](#privacy) · [Contribute](#contribute) · [Discussions](https://github.com/ashishnanda19/pinchkin/discussions)

<img src="docs/images/stage.jpg" alt="The Music Stage: a cover on the left and large lyrics on the right, in the colours of the cover" width="860">

</div>

## Install

```sh
brew install --cask ashishnanda19/pinchkin/pinchkin
```

You need an Apple silicon Mac with **macOS 27**. On a Mac without a notch, Pinchkin draws a small pill at the top of the screen.

<details>
<summary><b>Other ways to install</b></summary>

**Disk image:** download `Pinchkin-VERSION.dmg` from the [latest release](https://github.com/ashishnanda19/pinchkin/releases/latest), open it, and drag Pinchkin to Applications.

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

<table>
<tr>
<td width="50%"><img src="docs/images/music.png" alt="The notch with a song, its timeline and the volume"></td>
<td width="50%"><img src="docs/images/files.png" alt="The notch with files on the shelf"></td>
</tr>
<tr>
<td><b>Music</b><br>Apple Music and Spotify, with timeline, volume and lyrics. On the desktop, the <b>Music Stage</b> shows the words as they are sung, also on the lock screen.</td>
<td><b>Files</b><br>Drop files on the notch and take them out anywhere. Rename, compress, convert, read text from pictures, or send them by AirDrop.</td>
</tr>
<tr>
<td><img src="docs/images/chat.png" alt="A conversation with Claude in the notch"></td>
<td><img src="docs/images/tools.png" alt="The notch with all its tools"></td>
</tr>
<tr>
<td><b>Claude and ChatGPT</b><br>Ask by typing or by voice. They run through their own apps on your Mac, with your own account. No API key.</td>
<td><b>Tools</b><br>System load, clipboard, calls, prompter, weather, markets, converter, quick apps, and a volume for each app.</td>
</tr>
</table>

**And also:** your calendar and battery, a wave of light when AirDrop brings something, notifications at the notch, and approvals for Claude Code, Codex and Antigravity without leaving what you do.

<div align="center"><img src="docs/images/airdrop.gif" alt="A wave of light runs over the screen while a picture arrives by AirDrop, then the picture lies in the tray" width="700"></div>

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

- [Discussions](https://github.com/ashishnanda19/pinchkin/discussions) for questions and ideas
- [CONTRIBUTING.md](CONTRIBUTING.md) to build, test and send a change
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for how it is made, and the traps we already fell into

Every contribution comes as a pull request, and needs passing tests, the yes of [our bot](CONTRIBUTING.md#the-bot) and the maintainer's approval before it reaches `main`.

## Licence and thanks

[MIT](LICENSE). Pinchkin includes [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) (BSD 3-Clause), and uses lyrics from [LRCLIB](https://lrclib.net) and weather data from [Open-Meteo](https://open-meteo.com) (CC BY 4.0).

Pinchkin is an independent project. Apple, AirDrop, Claude, ChatGPT, Spotify, Yahoo and all other names and logos belong to their owners, who have nothing to do with it. Lyrics belong to their authors.
