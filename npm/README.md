# pinchkin

Installs, updates and removes [Pinchkin](https://github.com/ashishnanda19/pinchkin), an open source app that puts your music, files, AI chats and live tools into the notch of your Mac.

```sh
npx pinchkin@latest install     # installs the app, or updates it
npx pinchkin@latest uninstall   # moves the app to the Trash
npx pinchkin@latest uninstall --data   # its settings and caches too
```

Needs an Apple silicon Mac with macOS 27 and Node 20 or later.

The version of this package is the version of the app it installs. It downloads the disk image of that version from GitHub and installs it only if its Ed25519 signature, size and SHA-256 are right. It has no dependencies, runs nothing when npm installs it, and collects nothing.

Pinchkin is not notarized by Apple. A download in the browser or with Homebrew makes macOS ask you about that. A download by this command does not, so the check of the signature above is the only one.

Do you prefer Homebrew? `brew install --cask ashishnanda19/pinchkin/pinchkin`
