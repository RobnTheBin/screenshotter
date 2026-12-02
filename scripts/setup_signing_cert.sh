#!/usr/bin/env bash
set -euo pipefail

CERT_NAME="Screenshotter Dev"
SIGN_DIR="$HOME/.config/screenshotter"
SIGN_KEYCHAIN="$SIGN_DIR/signing.keychain-db"
SIGN_PASS_FILE="$SIGN_DIR/signing.pass"

find_existing_hash() {
  security find-identity -p codesigning "$SIGN_KEYCHAIN" 2>/dev/null \
    | sed -En 's/^[[:space:]]*[0-9]+\) ([0-9A-Fa-f]{40}) "'"${CERT_NAME}"'".*/\1/p' \
    | head -n 1 || true
}

if [[ -f "$SIGN_KEYCHAIN" && -f "$SIGN_PASS_FILE" ]]; then
  KC_PASS="$(cat "$SIGN_PASS_FILE")"
  security unlock-keychain -p "$KC_PASS" "$SIGN_KEYCHAIN" >/dev/null 2>&1 || true
  EXISTING_HASH="$(find_existing_hash)"
  if [[ -n "$EXISTING_HASH" ]]; then
    echo "Found existing '${CERT_NAME}' certificate (${EXISTING_HASH})."
    exit 0
  fi
fi

mkdir -p "$SIGN_DIR"
chmod 700 "$SIGN_DIR"

KC_PASS="$(/usr/bin/openssl rand -hex 24)"
umask 077
printf '%s' "$KC_PASS" > "$SIGN_PASS_FILE"
chmod 600 "$SIGN_PASS_FILE"

rm -f "$SIGN_KEYCHAIN"
security create-keychain -p "$KC_PASS" "$SIGN_KEYCHAIN"
chmod 600 "$SIGN_KEYCHAIN"
security set-keychain-settings "$SIGN_KEYCHAIN"
security unlock-keychain -p "$KC_PASS" "$SIGN_KEYCHAIN"

TMPDIR="$(mktemp -d)"
trap 'rm -rf "$TMPDIR"' EXIT

cat > "$TMPDIR/openssl.cnf" << 'EOF'
[req]
default_bits       = 2048
prompt             = no
default_md         = sha256
distinguished_name = dn
x509_extensions    = v3_codesign

[dn]
CN = Screenshotter Dev

[v3_codesign]
basicConstraints = critical, CA:FALSE
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
EOF

/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes \
  -keyout "$TMPDIR/key.pem" \
  -out "$TMPDIR/cert.pem" \
  -days 3650 \
  -config "$TMPDIR/openssl.cnf" \
  >/dev/null 2>&1

P12_PASS="$(/usr/bin/openssl rand -hex 24)"

/usr/bin/openssl pkcs12 -export \
  -inkey "$TMPDIR/key.pem" \
  -in "$TMPDIR/cert.pem" \
  -out "$TMPDIR/cert.p12" \
  -passout "pass:${P12_PASS}" \
  -name "$CERT_NAME" \
  >/dev/null 2>&1

security import "$TMPDIR/cert.p12" \
  -k "$SIGN_KEYCHAIN" \
  -P "$P12_PASS" \
  -T /usr/bin/codesign \
  -T /usr/bin/security \
  >/dev/null

security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KC_PASS" "$SIGN_KEYCHAIN" >/dev/null

NEW_HASH="$(find_existing_hash)"
if [[ -z "$NEW_HASH" ]]; then
  echo "Error: Failed to locate '${CERT_NAME}' certificate after import." >&2
  exit 1
fi

echo "Created '${CERT_NAME}' code signing certificate (${NEW_HASH}) in ${SIGN_KEYCHAIN}."
