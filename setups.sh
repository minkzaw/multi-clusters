#!/usr/bin/env bash
set -e

# ==========================================
# Defaults
# ==========================================
K8S_VERSION="v1.33.0"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ISTIO_DIR="$HOME/.local/istio-1.20.1"
CERTS_DIR="$SCRIPT_DIR/certs"

KUBECONFIG_DIR="$HOME/.kube"
FINAL_KUBECONFIG="$KUBECONFIG_DIR/kind.yaml"
SYSCTL_FILE="/etc/sysctl.d/99-inotify.conf"

KUBECTL="$HOME/.local/bin/kubectl-1-33-0"

# ==========================================
# Parse arguments
# ==========================================
for arg in "$@"; do
  key="${arg%%=*}"
  value="${arg#*=}"

  case "$key" in
    site1Name) SITE1_NAME="$value" ;;
    site2Name) SITE2_NAME="$value" ;;
    *) echo "Unknown argument: $key" ;;
  esac
done

# ==========================================
# Validation
# ==========================================
if [[ -z "$SITE1_NAME" ]]; then
  echo "Usage: ./setup.sh site1Name=<name> [site2Name=<name>]"
  exit 1
fi

if [[ -n "$SITE2_NAME" && "$SITE1_NAME" == "$SITE2_NAME" ]]; then
  echo "ERROR: site1Name and site2Name must be different"
  exit 1
fi

[[ ! -x "$KUBECTL" ]] && { echo "kubectl not found"; exit 1; }

mkdir -p "$KUBECONFIG_DIR"
rm -f "$FINAL_KUBECONFIG"

# ==========================================
# Sysctl
# ==========================================
setup_inotify() {
  if [[ ! -f "$SYSCTL_FILE" ]]; then
    sudo tee "$SYSCTL_FILE" > /dev/null <<EOF
fs.inotify.max_user_instances=20000000
fs.inotify.max_user_watches=20000000
EOF
  fi
  sudo sysctl --system > /dev/null 2>&1
}

# ==========================================
# Create cluster (FIXED CIDR)
# ==========================================
create_and_merge_cluster() {
  local NAME=$1
  local INDEX=$2
  local DNS_DOMAIN="${NAME}.lan"

  local POD_SUBNET="10.$((10+INDEX)).0.0/16"
  local SERVICE_SUBNET="10.$((20+INDEX)).0.0/16"

  echo "Creating $NAME with:"
  echo "  Pod CIDR: $POD_SUBNET"
  echo "  Service CIDR: $SERVICE_SUBNET"

  sudo kind delete cluster --name "$NAME" >/dev/null 2>&1 || true

  sudo kind create cluster --name "$NAME" --config - <<EOF
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
name: ${NAME}

networking:
  podSubnet: "$POD_SUBNET"
  serviceSubnet: "$SERVICE_SUBNET"

nodes:
- role: control-plane
  image: kindest/node:${K8S_VERSION}
- role: worker
  image: kindest/node:${K8S_VERSION}
- role: worker
  image: kindest/node:${K8S_VERSION}
EOF

  TMP=$(mktemp)
  sudo kind get kubeconfig --name "$NAME" > "$TMP"
  sudo chown "$USER:$USER" "$TMP"

  export KUBECONFIG="${FINAL_KUBECONFIG:+$FINAL_KUBECONFIG:}$TMP"

  "$KUBECTL" config view --flatten > "${FINAL_KUBECONFIG}.tmp"
  mv "${FINAL_KUBECONFIG}.tmp" "$FINAL_KUBECONFIG"

  "$KUBECTL" config delete-context "$NAME" 2>/dev/null || true
  "$KUBECTL" config rename-context "kind-${NAME}" "$NAME"

  rm -f "$TMP"
}

# ==========================================
# MetalLB
# ==========================================
install_metallb() {
  local NAME=$1

  "$KUBECTL" --context="$NAME" apply -f \
    https://raw.githubusercontent.com/metallb/metallb/v0.16.1/config/manifests/metallb-native.yaml

  "$KUBECTL" --context="$NAME" wait -n metallb-system \
    --for=condition=ready pod --all --timeout=120s
}

configure_metallb_pool() {
  local NAME=$1
  local RANGE=$2

  "$KUBECTL" --context="$NAME" apply -f - <<EOF
apiVersion: metallb.io/v1beta1
kind: IPAddressPool
metadata:
  name: ${NAME}-pool
  namespace: metallb-system
spec:
  addresses:
  - ${RANGE}
---
apiVersion: metallb.io/v1beta1
kind: L2Advertisement
metadata:
  name: ${NAME}-adv
  namespace: metallb-system
EOF
}

# ==========================================
# MAIN
# ==========================================
setup_inotify

echo "===== Creating Clusters ====="
create_and_merge_cluster "$SITE1_NAME" 0
[[ -n "$SITE2_NAME" ]] && create_and_merge_cluster "$SITE2_NAME" 1

echo "===== Installing MetalLB ====="
install_metallb "$SITE1_NAME"
configure_metallb_pool "$SITE1_NAME" "10.4.1.231-10.4.1.235"

if [[ -n "$SITE2_NAME" ]]; then
  install_metallb "$SITE2_NAME"
  configure_metallb_pool "$SITE2_NAME" "10.4.1.236-10.4.1.240"
fi

echo "Waiting for stabilization..."
sleep 5

echo "COMPLETE: infra + MetalLB"
echo "Kubeconfig: $FINAL_KUBECONFIG"
