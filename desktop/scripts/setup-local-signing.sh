#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
name='Veles Local Development'
keychain="$(security default-keychain -d user | sed 's/^ *"//; s/"$//')"
temporary="$(mktemp -d "${TMPDIR:-/tmp}/veles-signing.XXXXXX")"
trap 'rm -rf "$temporary"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
umask 077

if ! security find-certificate -c "$name" "$keychain" >/dev/null 2>&1; then
  cat > "$temporary/certificate.conf" <<'CONFIG'
[req]
distinguished_name = subject
x509_extensions = extensions
prompt = no
[subject]
CN = Veles Local Development
[extensions]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CONFIG
  /usr/bin/openssl req -x509 -newkey rsa:3072 -nodes -sha256 -days 3650 \
    -config "$temporary/certificate.conf" \
    -keyout "$temporary/key.pem" -out "$temporary/certificate.pem" 2> "$temporary/openssl.log" || {
      cat "$temporary/openssl.log" >&2; exit 1;
    }
  # Ключ доступен codesign, но не всем приложениям. Временный PEM удаляется trap.
  /usr/bin/openssl rsa -in "$temporary/key.pem" -out "$temporary/rsa.pem" 2> "$temporary/openssl.log" || {
    cat "$temporary/openssl.log" >&2; exit 1;
  }
  security import "$temporary/rsa.pem" -k "$keychain" -t priv -f openssl -T /usr/bin/codesign
  security import "$temporary/certificate.pem" -k "$keychain" -t cert
fi

security find-certificate -c "$name" -p "$keychain" > "$temporary/certificate.pem"
# Пользовательское доверие только для подписи кода; SSL и системное хранилище не меняются.
identity="$(/usr/bin/openssl x509 -in "$temporary/certificate.pem" -noout -fingerprint -sha1 | cut -d= -f2 | tr -d ':')"
if ! security find-identity -v -p codesigning "$keychain" | grep -F "$identity" >/dev/null; then
  security add-trusted-cert -r trustRoot -p codeSign -k "$keychain" "$temporary/certificate.pem"
fi
security find-identity -v -p codesigning "$keychain" | grep -F "$identity" >/dev/null || {
  echo 'Local signing identity is unavailable. Unlock the login keychain and check the certificate and private key; do not recreate them.' >&2
  exit 1
}
/usr/bin/openssl x509 -in "$temporary/certificate.pem" -outform DER -out "$temporary/certificate.der"
mkdir -p "$root/build/signing-tools"
xcrun swiftc "$root/scripts/local-signing-key.swift" -o "$root/build/signing-tools/local-signing-key"
"$root/build/signing-tools/local-signing-key" "$temporary/certificate.der"
cat > "$root/macos/Runner/Configs/Signing.local.xcconfig" <<CONFIG
// Локальная идентичность; не добавлять в Git и не пересоздавать между сборками.
CODE_SIGN_IDENTITY = $identity
CONFIG
echo 'Local signing configured. Restart Veles after rebuilding; the new identity may require one new permission grant.'
echo 'If codesign repeatedly asks for key access, run make local-signing-access in your own Terminal once.'
