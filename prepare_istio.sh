#!/usr/bin/env bash
set -e

export KUBECONFIG=~/.kube/kind.yaml

KUBECTL="$HOME/.local/bin/kubectl-1-33-0"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CERTS_DIR="$SCRIPT_DIR/certs"

# ==========================================
# Apply cacerts function
# ==========================================
apply_cacerts() {
  local CTX=$1
  local DOMAIN="${CTX}.lan"
  local SITE_DIR="$CERTS_DIR/${DOMAIN}_certs"

  echo "==== Applying cacerts on $CTX ===="

  # ✅ Ensure namespace exists
  $KUBECTL --context="$CTX" create namespace istio-system 2>/dev/null || true

  # ✅ Wait until namespace is ready (race-safe)
  until $KUBECTL --context="$CTX" get ns istio-system >/dev/null 2>&1; do
    sleep 1
  done

  # ✅ Remove old cacerts (idempotent)
  $KUBECTL --context="$CTX" delete secret cacerts -n istio-system 2>/dev/null || true

  # ✅ Create secret using correct paths
  $KUBECTL --context="$CTX" create secret generic cacerts -n istio-system \
    --from-file=ca-key.pem="$SITE_DIR/ca-key.pem" \
    --from-file=ca-cert.pem="$SITE_DIR/ca-cert.pem" \
    --from-file=root-cert.pem="$CERTS_DIR/root_certs/root-cert.pem" \
    --from-file=cert-chain.pem="$SITE_DIR/cert-chain.pem"

  echo "✅ cacerts applied on $CTX"
}

# ==========================================
# Execute for clusters
# ==========================================
apply_cacerts site1
apply_cacerts site2

echo "====================================="
echo "✅ All clusters initialized with custom CA"
echo "====================================="
