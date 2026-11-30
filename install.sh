#!/usr/bin/env bash
# One-command install of GPU Operator + HAMi on a Kubernetes cluster with NVIDIA GPU nodes
# (tested on GreenNode VKS). Needs: kubectl (pointing at the cluster), helm 3, Internet access from the nodes.
#
#   ./install.sh                 # auto-detects GPU nodes
#   GPU_NODES="node-a node-b" ./install.sh   # or name them yourself
#   CONSUMER_GPU=1 ./install.sh              # GeForce cards (RTX 2080 Ti, 4090...): proprietary module, GSP off
set -euo pipefail
cd "$(dirname "$0")"
# shellcheck disable=SC1091
. ./versions.env
# shellcheck disable=SC1091
. ./lib.sh

need() { command -v "$1" >/dev/null || { echo "Missing tool: $1"; exit 1; }; }
need kubectl; need helm
kubectl version >/dev/null 2>&1 || { echo "kubectl cannot reach the cluster (check KUBECONFIG)"; exit 1; }

# Kubernetes version of the API server, e.g. v1.32.9 (HAMi's kube-scheduler image must match it)
K8S_VERSION="$(kubectl version -o json | select_server_version | parse_k8s_version)" || { echo "Cannot read a vX.Y.Z cluster version"; exit 1; }
echo "==> Cluster version: $K8S_VERSION"

# Another device plugin would break VRAM isolation
if kubectl get pods -A 2>/dev/null | grep -E 'nvidia-device-plugin' | grep -v hami >/dev/null; then
  echo "Found an existing NVIDIA device plugin. Remove it first: only one device plugin may run."; exit 1
fi

helm repo add nvidia https://helm.ngc.nvidia.com/nvidia >/dev/null
helm repo add hami https://project-hami.github.io/HAMi/ >/dev/null
helm repo update >/dev/null

echo "==> Installing GPU Operator $GPU_OPERATOR_VERSION"
EXTRA=()
if [ -n "${DRIVER_VERSION:-}" ]; then EXTRA+=(--set "driver.version=$DRIVER_VERSION"); fi
if [ "${CONSUMER_GPU:-0}" = "1" ]; then
  # GeForce cards: proprietary kernel module with the GSP firmware switched off (see README).
  echo "==> CONSUMER_GPU=1: proprietary kernel module, GSP firmware off"
  kubectl create namespace gpu-operator --dry-run=client -o yaml | kubectl apply -f - >/dev/null
  kubectl apply -f manifests/kernel-module-params-cm.yaml >/dev/null
  EXTRA+=(-f values/consumer-gpu.yaml)
fi
helm upgrade --install gpu-operator nvidia/gpu-operator --version "$GPU_OPERATOR_VERSION" \
  -n gpu-operator --create-namespace -f values/gpu-operator.yaml ${EXTRA[@]+"${EXTRA[@]}"}

echo "==> Selecting GPU nodes"
if [ -z "${GPU_NODES:-}" ]; then
  for _ in $(seq 1 60); do   # NFD labels nodes that have an NVIDIA PCI device (vendor 10de)
    GPU_NODES="$(kubectl get nodes -l feature.node.kubernetes.io/pci-10de.present=true -o name 2>/dev/null | sed 's#node/##' | tr '\n' ' ')"
    [ -n "$GPU_NODES" ] && break
    sleep 5
  done
fi
[ -n "$GPU_NODES" ] || { echo "No GPU node found. Set GPU_NODES=\"<node>\" and re-run."; exit 1; }
for n in $GPU_NODES; do kubectl label node "$n" gpu=true --overwrite >/dev/null; echo "labeled $n"; done

echo "==> Waiting for the driver to build and load (several minutes)"
# ClusterPolicy reports "ready" while no GPU node has been discovered yet (nothing to deploy), so that alone
# is not enough: also wait until the driver DaemonSet exists and all of its pods are ready.
STATE=""
for _ in $(seq 1 120); do
  STATE="$(kubectl get clusterpolicy cluster-policy -o jsonpath='{.status.state}' 2>/dev/null || true)"
  DESIRED="$(kubectl -n gpu-operator get ds -l app=nvidia-driver-daemonset -o jsonpath='{.items[0].status.desiredNumberScheduled}' 2>/dev/null || true)"
  READY="$(kubectl -n gpu-operator get ds -l app=nvidia-driver-daemonset -o jsonpath='{.items[0].status.numberReady}' 2>/dev/null || true)"
  if [ "$STATE" = "ready" ] && [ "${DESIRED:-0}" -ge 1 ] && [ "${READY:-0}" = "$DESIRED" ]; then break; fi
  sleep 10
done
if [ "$STATE" != "ready" ] || [ "${DESIRED:-0}" -lt 1 ] || [ "${READY:-0}" != "${DESIRED:-0}" ]; then
  echo "Driver not ready (ClusterPolicy: ${STATE:-unknown}, driver pods ready: ${READY:-0}/${DESIRED:-0})."
  echo "Check: kubectl -n gpu-operator get pods ; kubectl -n gpu-operator logs ds/nvidia-driver-daemonset -c nvidia-driver-ctr"
  exit 1
fi

echo "==> Installing HAMi $HAMI_VERSION"
helm upgrade --install hami hami/hami --version "$HAMI_VERSION" -n kube-system \
  -f values/hami.yaml --set "scheduler.kubeScheduler.image.tag=$K8S_VERSION"

echo "==> Done. Run ./verify.sh"
