#!/usr/bin/env bash
# Ensure a stable local codesigning identity exists for MeoLaunch.
#
# Ad-hoc signatures (`codesign -s -`) bind TCC to the binary CDHash, so every
# rebuild invalidates Accessibility. A fixed certificate identity keeps the
# designated requirement stable across installs:
#   identifier "com.meetrice.meolaunch" and certificate leaf = H"…"
#
# Usage:
#   ./Scripts/ensure_codesign_identity.sh           # create if missing; print name
#   CODESIGN_IDENTITY="MeoLaunch Dev" ./Scripts/ensure_codesign_identity.sh
#
# Prints the identity name on stdout (last line). Logs go to stderr.
#
set -euo pipefail

NAME="${CODESIGN_IDENTITY:-MeoLaunch Dev}"
if [[ -z "$NAME" || "$NAME" == "-" ]]; then
  NAME="MeoLaunch Dev"
fi

SUDO_PASS="${SUDO_PASS:-dddd}"

KC="$HOME/Library/Keychains/login.keychain-db"
if [[ ! -f "$KC" ]]; then
  KC="$HOME/Library/Keychains/login.keychain"
fi

valid_identity_exists() {
  security find-identity -v -p codesigning 2>/dev/null | grep -F "\"$NAME\"" >/dev/null 2>&1
}

any_identity_exists() {
  security find-identity -p codesigning 2>/dev/null | grep -F "\"$NAME\"" >/dev/null 2>&1
}

trust_leaf_cert() {
  local pem="$1"
  # Login keychain trust (best-effort)
  security add-trusted-cert -d -r trustRoot -k "$KC" "$pem" >/dev/null 2>&1 || true
  # System keychain trust — required for find-identity -v / codesign to treat it as valid
  echo "$SUDO_PASS" | sudo -S security add-trusted-cert -d -r trustRoot \
    -k /Library/Keychains/System.keychain "$pem" >/dev/null 2>&1 || true
}

export_and_trust_existing() {
  local pem
  pem="$(mktemp -t meolaunch_cert.XXXXXX).pem"
  if security find-certificate -c "$NAME" -p "$KC" >"$pem" 2>/dev/null; then
    trust_leaf_cert "$pem"
  fi
  rm -f "$pem"
}

allow_codesign_key() {
  security unlock-keychain -p "$SUDO_PASS" "$KC" 2>/dev/null || \
    security unlock-keychain "$KC" 2>/dev/null || true
  security set-key-partition-list \
    -S apple-tool:,apple:,codesign: \
    -s -k "$SUDO_PASS" "$KC" >/dev/null 2>&1 || \
  security set-key-partition-list \
    -S apple-tool:,apple:,codesign: \
    -s -k "" "$KC" >/dev/null 2>&1 || true
}

if valid_identity_exists; then
  echo "    codesign identity OK: $NAME" >&2
  echo "$NAME"
  exit 0
fi

# Cert may already be imported but untrusted (CSSMERR_TP_NOT_TRUSTED)
if any_identity_exists; then
  echo "    Trusting existing identity: $NAME" >&2
  export_and_trust_existing
  allow_codesign_key
  if valid_identity_exists; then
    echo "    codesign identity OK: $NAME" >&2
    echo "$NAME"
    exit 0
  fi
fi

echo "    Creating local codesign identity: $NAME" >&2

TMP="$(mktemp -d /tmp/meolaunch_codesign.XXXXXX)"
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT

cat >"$TMP/openssl.cnf" <<EOF
[ req ]
default_bits       = 2048
distinguished_name = req_dn
x509_extensions    = codesign_ext
prompt             = no

[ req_dn ]
CN = ${NAME}

[ codesign_ext ]
basicConstraints       = critical,CA:FALSE
keyUsage               = critical,digitalSignature
extendedKeyUsage       = critical,codeSigning
subjectKeyIdentifier   = hash
EOF

# Prefer system/LibreSSL if Homebrew OpenSSL PKCS12 is incompatible — try both.
OPENSSL_BIN="$(command -v /usr/bin/openssl || true)"
[[ -x "$OPENSSL_BIN" ]] || OPENSSL_BIN="$(command -v openssl)"

"$OPENSSL_BIN" req -new -newkey rsa:2048 -nodes \
  -keyout "$TMP/key.pem" -out "$TMP/csr.pem" \
  -config "$TMP/openssl.cnf" >/dev/null 2>&1

"$OPENSSL_BIN" x509 -req -days 3650 \
  -in "$TMP/csr.pem" -signkey "$TMP/key.pem" \
  -out "$TMP/cert.pem" \
  -extfile "$TMP/openssl.cnf" -extensions codesign_ext >/dev/null 2>&1

P12_PASS="meolaunch-local"
# macOS `security import` needs legacy PKCS12 (3DES/SHA1); OpenSSL 3+ defaults to AES.
pkcs12_export() {
  local bin="$1"
  if "$bin" pkcs12 -help 2>&1 | grep -q -- '-legacy'; then
    "$bin" pkcs12 -export \
      -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
      -out "$TMP/cert.p12" -passout "pass:${P12_PASS}" \
      -name "$NAME" -legacy
  else
    "$bin" pkcs12 -export \
      -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
      -out "$TMP/cert.p12" -passout "pass:${P12_PASS}" \
      -name "$NAME" \
      -certpbe PBE-SHA1-3DES -keypbe PBE-SHA1-3DES -macalg sha1
  fi
}

if ! pkcs12_export "$OPENSSL_BIN" >/dev/null 2>&1; then
  # Fallback: Homebrew openssl with explicit legacy ciphers
  if command -v /opt/homebrew/bin/openssl >/dev/null 2>&1; then
    pkcs12_export /opt/homebrew/bin/openssl >/dev/null 2>&1 || true
  fi
fi

if [[ ! -s "$TMP/cert.p12" ]]; then
  echo "ensure_codesign_identity: PKCS12 export failed" >&2
  exit 1
fi

allow_codesign_key

# Remove any prior broken/untrusted leaf with the same name before re-import
security delete-certificate -c "$NAME" "$KC" >/dev/null 2>&1 || true

if ! security import "$TMP/cert.p12" -k "$KC" -P "$P12_PASS" \
  -T /usr/bin/codesign -T /usr/bin/security >/dev/null 2>&1; then
  echo "ensure_codesign_identity: Keychain import failed for \"$NAME\"" >&2
  exit 1
fi

trust_leaf_cert "$TMP/cert.pem"
allow_codesign_key

if ! valid_identity_exists; then
  echo "ensure_codesign_identity: \"$NAME\" imported but not a valid codesign identity" >&2
  echo "    Try: sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain <cert.pem>" >&2
  exit 1
fi

echo "    Created codesign identity: $NAME" >&2
echo "$NAME"
