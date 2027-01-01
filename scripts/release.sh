#!/bin/zsh
# Publishes a new version everywhere: release.sh 0.8.0 "What is new, one point per line"
#   1. raises the version in the project and in the npm package, adds it to CHANGELOG.md, commits and pushes
#   2. builds and signs the disk image on this Mac, and signs the feed that installed copies read
#   3. makes the release on GitHub with both files
#   4. brings the Homebrew cask to the new version
#   5. npm: the workflow npm.yml publishes the package as soon as the release is there. Until it is set up, this script
#      does it if you are signed in to npm, and otherwise tells you how.
# Can be run again with the same version if a step has failed. Both private keys stay on this Mac (see sign.sh).
cd "${0:A:h:h}" || exit 1
set -e -o pipefail
version=$1; notes=$2
REPO=ashishnanda19/pinchkin; TAP=ashishnanda19/homebrew-pinchkin
KEY=${KEY:-$HOME/Library/Application Support/NotchStage Release/update-key}
fail() { echo "FAIL $1"; exit 1; }
[[ "$version" == <->.<->.<-> && -n "$notes" ]] || { echo "usage: release.sh 0.8.0 \"What is new\""; exit 1; }
[[ -f "$KEY" ]] || fail "there is no private key at $KEY"
[[ "$(git branch --show-current)" == main ]] || fail "this is not main"
[[ -z "$(git status --porcelain --untracked-files=no)" ]] || fail "there are changes that are not committed"
gh auth status >/dev/null 2>&1 || fail "sign in with: gh auth login"
git fetch -q origin main && git merge-base --is-ancestor origin/main HEAD || fail "main on GitHub has changes that are not here"
[[ "$(gh release view v$version -R $REPO --json isDraft --jq .isDraft 2>/dev/null)" != false ]] || fail "version $version is already published"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
project=NotchStage.xcodeproj/project.pbxproj; sources=Packages/Updates/Sources/Updates

# 1. The version.
if ! grep -q "MARKETING_VERSION = $version;" $project; then
  build=$(grep -m1 -oE 'CURRENT_PROJECT_VERSION = [0-9]+' $project | grep -oE '[0-9]+')
  sed -i '' -E "s/MARKETING_VERSION = [0-9.]+;/MARKETING_VERSION = $version;/; s/CURRENT_PROJECT_VERSION = [0-9]+;/CURRENT_PROJECT_VERSION = $((build + 1));/" $project
fi
[[ "$(node -p 'require("./npm/package.json").version')" == "$version" ]] || npm --prefix npm version --no-git-tag-version "$version" >/dev/null
if ! grep -q "^## $version " CHANGELOG.md; then
  { echo "# Changelog"; echo; echo "## $version ($(date +%F))"; print -r -- "$notes" | sed 's/^/- /'; tail -n +2 CHANGELOG.md; } >$work/changelog; cp $work/changelog CHANGELOG.md
fi
git add $project npm/package.json CHANGELOG.md
git diff --cached --quiet || git commit -q -m "Version $version"

# 2. The image and the feed.
swiftc -o $work/sign scripts/update/main.swift $sources/Release.swift
grep -qF "$($work/sign key "$KEY")" $sources/UpdateFeed.swift || fail "the app does not know this key"
scripts/make-dmg.sh
info=DerivedData/release/Build/Products/Release/Pinchkin.app/Contents/Info.plist
value() { plutil -extract $1 raw $info; }
[[ "$(value CFBundleShortVersionString)" == "$version" ]] || fail "the app has another version"
image=dist/Pinchkin-$version.dmg
$work/sign sign "$KEY" $image $version $(value CFBundleVersion) $(value LSMinimumSystemVersion) "$notes" >$work/update.json
sha=$(shasum -a 256 $image | cut -d' ' -f1)

# 3. GitHub. As a draft first, so that nobody sees a release without its files.
git push -q origin main
print -r -- "$notes" | sed 's/^/- /' >$work/notes
cat >>$work/notes <<NOTES

**Install:** \`brew install --cask ${TAP/homebrew-/}/pinchkin\`, \`npx pinchkin@latest install\`, or the disk image below. Needs an Apple silicon Mac with macOS 27. [How to open it the first time](https://github.com/$REPO#the-first-start)

SHA-256 of the disk image: \`$sha\`
NOTES
# A draft that an earlier try has left holds an older image. Published releases never get this far (see above).
if gh release view v$version -R $REPO --json isDraft >/dev/null 2>&1; then gh release delete v$version -R $REPO --yes; fi
gh release create v$version $image $work/update.json -R $REPO --draft --target "$(git rev-parse HEAD)" --title "Pinchkin $version" --notes-file $work/notes >/dev/null
gh release edit v$version -R $REPO --draft=false --latest >/dev/null
[[ "$(curl -sL "https://github.com/$REPO/releases/download/v$version/Pinchkin-$version.dmg" | shasum -a 256 | cut -d' ' -f1)" == $sha ]] || fail "the image on GitHub is not the one from here"
echo "PASS https://github.com/$REPO/releases/tag/v$version"

# 4. Homebrew.
git clone -q "https://github.com/$TAP.git" $work/tap
git -C $work/tap config credential.https://github.com.helper '!gh auth git-credential'
sed -i '' -E "s/^  version \".*\"/  version \"$version\"/; s/^  sha256 \".*\"/  sha256 \"$sha\"/" $work/tap/Casks/pinchkin.rb
if [[ -n "$(git -C $work/tap status --porcelain)" ]]; then
  git -C $work/tap -c user.name="$(git config user.name)" -c user.email="$(git config user.email)" commit -qam "Pinchkin $version"
  git -C $work/tap push -q origin HEAD
fi
echo "PASS Homebrew has version $version"

# 5. npm.
if [[ "$(gh variable get NPM_READY -R $REPO 2>/dev/null)" == true ]]; then echo "PASS npm: GitHub publishes the package now, see https://github.com/$REPO/actions/workflows/npm.yml"
elif npm whoami >/dev/null 2>&1; then (cd npm && npm publish) && echo "PASS npm has version $version"
else echo "OPEN npm: sign in with 'npm login', then run: cd npm && npm publish"; fi
