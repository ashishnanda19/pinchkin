# Contributing to Pinchkin

Thank you for helping. Bug reports, ideas, design feedback and code are all welcome.

## Ask or suggest something
- **Question or idea:** open a [discussion](https://github.com/pinchkin/pinchkin/discussions).
- **Bug:** open an [issue](https://github.com/pinchkin/pinchkin/issues/new/choose) with your macOS version, your Mac, and the steps.
- **Security problem:** please do not open an issue. See [SECURITY.md](SECURITY.md).

For anything larger than a small fix, talk about it first. It saves you work if the idea does not fit.

## Build it
You need an Apple silicon Mac with macOS 27 and Xcode 27.3.

```sh
git clone https://github.com/pinchkin/pinchkin.git
cd pinchkin
xcodebuild -project NotchStage.xcodeproj -scheme NotchStage -configuration Debug -derivedDataPath DerivedData build
open DerivedData/Build/Products/Debug/Pinchkin.app
```

Quit an installed Pinchkin first. Both have the same bundle id and share one notch.

The Xcode project still has the product's first name, NotchStage.

## Test it
```sh
scripts/test.sh          # all unit tests, in parallel
scripts/probe.sh         # drives the built app through its states and takes pictures
scripts/probe.sh tools   # the same for the tools; the top of the script lists every mode
```

`scripts/film.sh` films a scene for the README, and `FILM=FOLDER scripts/probe.sh tools` takes the still pictures. Both show only Pinchkin itself over a picture you choose, never your screen.

The probes use sample data. Three modes touch real services: `chat` asks your Claude and ChatGPT one short question each, and `music-controls` and `music-drift` play your real music.

macOS ties permissions to the signature of an app. `scripts/sign.sh --create` makes a certificate of your own, once, so that macOS does not ask again after every build. Keep it out of the repository.

## Send a change
1. Fork the repository and make a branch.
2. Keep one pull request to one thing, and add a test for what you changed.
3. Run `scripts/test.sh`.
4. Open the pull request and fill in the form.

A pull request reaches `main` when the tests pass, the bot agrees, and the maintainer approves it.

### The bot
A bot reads every pull request and leaves one comment. It never runs your code. There are three answers:

- **Nothing unusual:** the tests and the maintainer come next.
- **The maintainer has to look first:** the change touches something sensitive, such as the build, the updates, a new server, another program or the deletion of files. That is often fine, and you do not have to do anything.
- **Something has to change:** it found a key or password, invisible characters, a finished program or archive, or a link out of the repository.

It works by [fixed rules](.github/bot/rules.mjs). When the AI part is switched on, Gemini also reads the title, description and changed lines, and points out possible harm and mistakes. They are sent to Google for that, which may use them to improve its products, so put nothing private into a pull request. Its comment says when that happened. Both can be wrong. Say so in a comment, and the maintainer decides.

## House rules for the code
- **Original work only.** Do not copy code, pictures or sounds from other apps.
- **Ask before** adding a dependency, a network connection, a permission, or a private macOS interface.
- **No invented interfaces.** If it is new in macOS, check it in the SDK or with a small compiled test.
- **Say what you checked.** Write what you ran and what you could not test.
- **Privacy first.** Nothing the user types, copies or plays may be logged or sent anywhere the README does not name.
- **Nothing that moves all the time in SwiftUI** inside the open panel. It repaints the glass in software. Use Core Animation or Metal.
- Every user action goes through `ActionDispatcher`. No module imports `App`.

[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) explains the modules and the traps we already fell into.

By contributing you agree that your work is published under the [MIT licence](LICENSE), and to follow the [code of conduct](CODE_OF_CONDUCT.md).
