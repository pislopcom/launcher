#!/bin/bash
# Makes a certificate in the login keychain that build.sh signs with, so that macOS keeps Launcher's permissions after a new build.
# It is only for signing code on this Mac, isn't trusted for anything else, and its key can't be exported.
# To remove it: Keychain Access, login, "Launcher Local Signing".
set -euo pipefail
NAME="Launcher Local Signing"
KEYCHAIN="$(security login-keychain | tr -d ' "')"
if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then echo "“${NAME}” is there already."; exit 0; fi
umask 077
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
cat > "$T/c.cnf" <<C
[req]
distinguished_name = n
x509_extensions = e
prompt = no
[n]
CN = $NAME
[e]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
C
/usr/bin/openssl req -x509 -newkey rsa:2048 -sha256 -nodes -days 3650 -config "$T/c.cnf" -keyout "$T/k.pem" -out "$T/c.pem" 2>/dev/null
PASS="$(/usr/bin/openssl rand -hex 16)"
/usr/bin/openssl pkcs12 -export -inkey "$T/k.pem" -in "$T/c.pem" -name "$NAME" -passout "pass:$PASS" -out "$T/c.p12"
# Only codesign may use the key, and -x keeps it from being exported.
security import "$T/c.p12" -k "$KEYCHAIN" -P "$PASS" -x -T /usr/bin/codesign >/dev/null
echo "Made “${NAME}”."
