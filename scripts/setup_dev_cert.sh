#!/usr/bin/env bash
set -euo pipefail

CERT_NAME="${1:-WiperFlow Local Dev}"

if security find-identity -v -p codesigning | grep -q "\"$CERT_NAME\""; then
  echo "OK: Code signing identity '$CERT_NAME' already exists."
  exit 0
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

cat > "$TMP_DIR/cert.cnf" << EOF
[req]
distinguished_name = req_distinguished_name
x509_extensions = codesign_ext
prompt = no

[req_distinguished_name]
CN = $CERT_NAME
O = WiperFlow Local Development

[codesign_ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF

openssl req -x509 -newkey rsa:2048 -nodes \
  -keyout "$TMP_DIR/key.pem" \
  -out "$TMP_DIR/cert.pem" \
  -days 3650 \
  -config "$TMP_DIR/cert.cnf" >/dev/null 2>&1

openssl pkcs12 -export \
  -out "$TMP_DIR/cert.p12" \
  -inkey "$TMP_DIR/key.pem" \
  -in "$TMP_DIR/cert.pem" \
  -passout pass:wiperflow >/dev/null 2>&1

LOGIN_KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
security import "$TMP_DIR/cert.p12" -k "$LOGIN_KEYCHAIN" -P wiperflow -T /usr/bin/codesign >/dev/null 2>&1 || {
  echo "WARN: Could not import certificate into login keychain."
  exit 0
}

# Attempt non-interactive trust only if possible; never hang headless terminals.
echo "Imported '$CERT_NAME' into login keychain."
if security find-identity -v -p codesigning | grep -q "\"$CERT_NAME\""; then
  echo "OK: '$CERT_NAME' is ready for stable code signing."
else
  echo "NOTE: Open Keychain Access -> '$CERT_NAME' -> Trust -> Code Signing: Always Trust to keep macOS Accessibility grants stable across rebuilds. Otherwise bundle_app.sh falls back to ad-hoc signing."
fi
