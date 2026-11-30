#!/usr/bin/env bash
# Removes HAMi first, then the GPU Operator. Order matters: HAMi keeps the NVIDIA driver busy,
# so the driver cannot be unloaded while HAMi still runs.
set -uo pipefail
helm uninstall hami -n kube-system 2>/dev/null || true
helm uninstall gpu-operator -n gpu-operator 2>/dev/null || true
echo "Removed. The 'gpu=true' node label and the gpu-operator namespace are left in place."
