#!/usr/bin/env bash
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CERTS_DIR="$SCRIPT_DIR/certs"

for arg in "$@"; do
  key="${arg%%=*}"
  value="${arg#*=}"

  case "$key" in
    site1Name) SITE1_NAME="$value" ;;
    site2Name) SITE2_NAME="$value" ;;
  esac
done

if [[ -z "$SITE1_NAME" ]]; then
  echo "Usage: $0 site1Name=<name> [site2Name=<name>]"
  exit 1
fi

if [[ -n "$SITE2_NAME" && "$SITE1_NAME" == "$SITE2_NAME" ]]; then
  echo "ERROR: site names must be different"
  exit 1
fi

# ==========================================
# Directories
# ==========================================
mkdir -p "$CERTS_DIR/root_certs"

ROOT_DIR="$CERTS_DIR/root_certs"

SITE1_DOMAIN="${SITE1_NAME}.lan"
SITE2_DOMAIN="${SITE2_NAME}.lan"

# ==========================================
# Generate Root CA (ONLY HERE)
# ==========================================
echo "===== Generating Root CA ====="

openssl genrsa -out "$ROOT_DIR/root-key.pem" 4096

openssl req -new -x509 -sha256 -days 3650 \
  -key "$ROOT_DIR/root-key.pem" \
  -out "$ROOT_DIR/root-cert.pem" \
  -subj "/O=istio.io/CN=Root CA" \
  -addext "basicConstraints=critical,CA:true" \
  -addext "keyUsage=critical,digitalSignature,nonRepudiation,keyEncipherment,keyCertSign"

# ==========================================
# Function: Generate intermediate CA
# ==========================================
generate_intermediate() {
  local NAME=$1
  local DOMAIN=$2
  local OUT_DIR="$CERTS_DIR/${DOMAIN}_certs"

  mkdir -p "$OUT_DIR"

  echo "===== Generating CA for $DOMAIN ====="

  # Key
  openssl genrsa -out "$OUT_DIR/ca-key.pem" 4096

  # CSR
  openssl req -new -sha256 \
    -key "$OUT_DIR/ca-key.pem" \
    -out "$OUT_DIR/${NAME}.csr" \
    -subj "/O=istio.io/CN=${DOMAIN} Intermediate CA"

  # Sign with ROOT (from root_certs ONLY)
  openssl x509 -req -sha256 -days 365 \
    -in "$OUT_DIR/${NAME}.csr" \
    -CA "$ROOT_DIR/root-cert.pem" \
    -CAkey "$ROOT_DIR/root-key.pem" \
    -CAcreateserial \
    -out "$OUT_DIR/ca-cert.pem" \
    -extfile <(printf "basicConstraints=critical,CA:true,pathlen:0\nkeyUsage=critical,digitalSignature,nonRepudiation,keyEncipherment,keyCertSign")

  # Chain
  cat "$OUT_DIR/ca-cert.pem" "$ROOT_DIR/root-cert.pem" > "$OUT_DIR/cert-chain.pem"

  # Copy root cert (required by Istio)
  cp "$ROOT_DIR/root-cert.pem" "$OUT_DIR/root-cert.pem"

  # Cleanup CSR ONLY
  rm -f "$OUT_DIR/${NAME}.csr"

  echo "✅ Done: $OUT_DIR"
}

# ==========================================
# Generate site certs
# ==========================================
generate_intermediate "$SITE1_NAME" "$SITE1_DOMAIN"

if [[ -n "$SITE2_NAME" ]]; then
  generate_intermediate "$SITE2_NAME" "$SITE2_DOMAIN"
fi

echo "====================================="
echo "✅ Certificates generated cleanly (NO DUPLICATES)"
echo "Location: $CERTS_DIR"
echo "====================================="
