#!/bin/bash
# One-time setup for Oat's release signing. Run it on your Mac from the repo:
#
#     scripts/setup-release-keys.sh
#
# It makes two keys and stores them as GitHub Actions secrets:
#
#   OAT_SPARKLE_KEY        signs each update; the app only installs updates
#                          signed with it (Sparkle).
#   OAT_SIGNING_P12        a self-signed code-signing certificate, so every
#   OAT_SIGNING_PASSWORD   build carries the same signature and macOS keeps
#                          the microphone and screen-recording permissions
#                          across updates.
#
# With the GitHub CLI (gh) signed in, it sets the secrets itself. Otherwise
# it writes them to a private folder and says where to paste them.
#
# Keep a copy of the keys somewhere safe (a password manager). If the update
# key is lost, installed copies can't take updates any more and need one
# manual reinstall of a build signed with a new key.
set -euo pipefail
umask 077

repo="${OAT_REPO:-edisonmoy/oat}"
name="Oat Release Signing"
out="$(mktemp -d "${TMPDIR:-/tmp}/oat-release-keys.XXXXXX")"
chmod 700 "$out"

# The update key: 32 random bytes (an Ed25519 seed).
head -c 32 /dev/urandom | base64 | tr -d '\n' > "$out/OAT_SPARKLE_KEY"

# The code-signing certificate: self-signed, valid for 20 years.
cat > "$out/cert.cnf" <<EOF
[req]
distinguished_name = dn
prompt = no
[dn]
CN = $name
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF
openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$out/cert.cnf" -extensions ext \
  -keyout "$out/key.pem" -out "$out/cert.pem" 2> /dev/null
head -c 24 /dev/urandom | base64 | tr -d '\n/+=' > "$out/OAT_SIGNING_PASSWORD"
password="$(cat "$out/OAT_SIGNING_PASSWORD")"
# macOS's keychain can't read the newer PKCS#12 encryption OpenSSL 3 uses
# by default, so ask for the legacy kind (LibreSSL makes it anyway).
if ! openssl pkcs12 -export -legacy -name "$name" -inkey "$out/key.pem" -in "$out/cert.pem" \
       -passout "pass:$password" -out "$out/signing.p12" 2> /dev/null; then
  openssl pkcs12 -export -name "$name" -inkey "$out/key.pem" -in "$out/cert.pem" \
    -passout "pass:$password" -out "$out/signing.p12"
fi
base64 < "$out/signing.p12" | tr -d '\n' > "$out/OAT_SIGNING_P12"
rm -f "$out/key.pem" "$out/cert.cnf"

secrets=(OAT_SPARKLE_KEY OAT_SIGNING_P12 OAT_SIGNING_PASSWORD)
if command -v gh > /dev/null && gh auth status > /dev/null 2>&1; then
  for s in "${secrets[@]}"; do
    gh secret set "$s" --repo "$repo" < "$out/$s"
  done
  echo "Set ${secrets[*]} on $repo."
  echo "A copy of the keys is in $out. Save them in a password manager, then delete the folder."
else
  echo "The GitHub CLI isn't signed in, so add the secrets by hand:"
  echo "  https://github.com/$repo/settings/secrets/actions -> New repository secret"
  for s in "${secrets[@]}"; do
    echo "  $s: paste the contents of $out/$s"
  done
  echo "For example: pbcopy < $out/OAT_SPARKLE_KEY"
  echo "Then save the keys in a password manager and delete $out."
fi
