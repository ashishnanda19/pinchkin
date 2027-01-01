#!/bin/zsh
# Signs a built app with Pinchkin's own certificate: sign.sh APP
# macOS ties permissions to the signature. Xcode's local one ("ad hoc") differs in every build, so macOS would ask for
# all permissions again after every update. This certificate stays the same, and so do the permissions.
# `sign.sh --create` makes the certificate, once. It is not one of Apple: on other Macs the app still counts as unsigned.
# It must never get lost or into the repository. It lies in a keychain of its own, which is not in the user's list.
set -e -o pipefail
STORE=${STORE:-$HOME/Library/Application Support/NotchStage Release}
keychain="$STORE/signing.keychain-db"; certificate="$STORE/signing.pem"
fail() { echo "FAIL $1"; exit 1; }

if [[ "$1" == --create ]]; then
  [[ ! -e "$keychain" && ! -e "$certificate" ]] || fail "there is already a certificate in $STORE"
  umask 077; mkdir -p "$STORE"
  work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
  cat >$work/request <<'REQUEST'
[req]
distinguished_name = name
x509_extensions = use
prompt = no
[name]
CN = Pinchkin Local Signing
[use]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
REQUEST
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config $work/request -keyout $work/key -out $work/certificate 2>/dev/null
  /usr/bin/openssl pkcs12 -export -inkey $work/key -in $work/certificate -out $work/both -passout pass:once
  # Protected by the rights of its folder, like the key for updates. Made elsewhere, so that nothing half done is kept.
  new=$work/signing.keychain-db
  security create-keychain -p "" $new
  security set-keychain-settings $new
  security import $work/both -f pkcs12 -k $new -P once -T /usr/bin/codesign >/dev/null
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "" $new >/dev/null
  security find-identity -p codesigning $new | grep -q "Pinchkin Local Signing" || fail "the certificate was not made"
  cp $new "$keychain"; cp $work/certificate "$certificate"
  echo "PASS the certificate is in $STORE"; exit 0
fi

app=$1
[[ -d "$app/Contents" ]] || { echo "usage: sign.sh APP | --create"; exit 1; }
[[ -f "$keychain" && -f "$certificate" ]] || fail "there is no certificate. Make it once with scripts/sign.sh --create"
hash=$(/usr/bin/openssl x509 -in "$certificate" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g')
security unlock-keychain -p "" "$keychain"
# From the inside out, because each signature covers what lies within.
for part in Contents/Helpers/MediaRemoteAdapterTestClient Contents/Frameworks/MediaRemoteAdapter.framework ""; do
  codesign --force --preserve-metadata=identifier,entitlements,flags,runtime --keychain "$keychain" --sign $hash "$app/$part" 2>&1 | grep -v "replacing existing signature" || true
done
codesign --verify --deep --strict "$app" || fail "the signature"
# What macOS remembers with a permission.
codesign -d -r- "$app" 2>/dev/null | grep -qi "certificate leaf = H\"$hash\"" || fail "the signature is not the permanent one"
