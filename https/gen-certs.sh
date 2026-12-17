#!/usr/bin/env bash
# Creates a local CA and a server certificate for PERFANA_HOST in https/certs/.
# Run once on the server, from the repository root:  ./https/gen-certs.sh
# Existing files are kept, so re-running does not replace a trusted CA.
set -euo pipefail

cd "$(dirname "$0")/.."
[[ -f .env ]] || { echo "ERROR: .env not found." >&2; exit 1; }

host="$(sed -n 's/^PERFANA_HOST=//p' .env | tail -1 | tr -d '"'\''\r')"
[[ -n "$host" ]] || { echo "ERROR: PERFANA_HOST is not set in .env." >&2; exit 1; }

if [[ "$host" =~ ^[0-9.]+$ ]]; then
  san="IP:$host"
else
  san="DNS:$host"
fi
san="$san,DNS:localhost,IP:127.0.0.1"

mkdir -p https/certs
cd https/certs

if [[ ! -f ca.key ]]; then
  echo "==> Creating local CA (https/certs/ca.crt)"
  openssl req -x509 -newkey rsa:4096 -sha256 -days 3650 -nodes \
    -keyout ca.key -out ca.crt -subj "/CN=Perfana local CA" 2>/dev/null
fi

if [[ ! -f server.key ]]; then
  echo "==> Creating server certificate for $host"
  openssl req -newkey rsa:2048 -nodes -keyout server.key -out server.csr \
    -subj "/CN=$host" 2>/dev/null
  printf 'subjectAltName=%s\nextendedKeyUsage=serverAuth\n' "$san" > san.ext
  openssl x509 -req -in server.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
    -out server.crt -days 825 -sha256 -extfile san.ext 2>/dev/null
  rm -f server.csr san.ext ca.srl
fi

chmod 600 ca.key server.key
echo "==> Done. Trust https/certs/ca.crt on each client that connects to Perfana."
echo "    RHEL: sudo cp https/certs/ca.crt /etc/pki/ca-trust/source/anchors/perfana-ca.crt && sudo update-ca-trust"
