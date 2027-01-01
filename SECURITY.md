# Security

## Report a problem
Please do not open a public issue. Use the [private form](https://github.com/ashishnanda19/pinchkin/security/advisories/new) instead. Write what happens, how to repeat it, and which version you use. You can expect a first answer within a week.

Only the newest version gets fixes.

## What is worth knowing
- **Not notarized.** Pinchkin is signed with its own certificate, not with one from Apple, so Apple has not scanned it. macOS warns about this when you open it for the first time. Only download it from this repository, its Homebrew tap or the `pinchkin` npm package.
- **Updates are signed** with an Ed25519 key that is not on GitHub. The app refuses an update with another signature, size or SHA-256.
- **Not sandboxed.** The app needs the notch, the lock screen, media controls and files you drop on it.
- **Permissions** are only asked for when you turn on what needs them: Accessibility (notifications, closing AirDrop's notice), Screen Recording (bending glass), System Audio Recording (volume of each app), Microphone (dictation), Calendar, Automation and the Downloads folder.
- **Private macOS interfaces:** MediaRemote, through a bundled adapter, for the music that is playing, and SkyLight for the lock screen.
- **Coding agents:** "Connect" adds one entry to the settings file of that agent. Questions go through a socket that only your user can open.

## How `main` is protected
Changes come in by pull request and need three things: passing tests, the yes of a [bot](CONTRIBUTING.md#the-bot) that looks for keys, hidden characters, finished programs and sensitive changes, and the maintainer's approval. The bot runs from `main`, so a pull request cannot change its own judge. Claude may read a change as well. It has no tools, can hold a change back, and can never clear what the rules found. Nobody can force a push. Only the maintainer's release script pushes directly. Secret scanning blocks keys from being pushed.
