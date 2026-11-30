#!/usr/bin/env bash
# Checks the install and proves VRAM isolation: two pods share one GPU, each sees only the memory it asked for.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
# shellcheck disable=SC1091
. ./versions.env
FAIL=0
ok()   { echo "PASS  $1"; }
bad()  { echo "FAIL  $1"; FAIL=1; }

# Stop early when the cluster is unreachable: otherwise "nothing found" would be reported as PASS.
if ! kubectl get nodes >/dev/null 2>&1; then
  echo "FAIL  cannot reach the cluster with kubectl (check KUBECONFIG / current context). Nothing was checked."
  exit 2
fi

if kubectl get pods -A 2>/dev/null | grep -E 'ImagePullBackOff|ErrImagePull' >/dev/null; then bad "no image pull errors"; else ok "no image pull errors"; fi

if [ "$(kubectl get clusterpolicy cluster-policy -o jsonpath='{.status.state}' 2>/dev/null)" = "ready" ]; then ok "GPU Operator ClusterPolicy ready"; else bad "GPU Operator ClusterPolicy ready"; fi

if kubectl -n gpu-operator get pods 2>/dev/null | grep -q 'nvidia-device-plugin'; then bad "only one device plugin (HAMi)"; else ok "only one device plugin (HAMi)"; fi

HAMI_RUNNING="$(kubectl -n kube-system get pods 2>/dev/null | grep -c 'hami.*Running')"
if [ "$HAMI_RUNNING" -ge 2 ]; then ok "HAMi scheduler and device plugin running"; else bad "HAMi scheduler and device plugin running"; fi

GPUS="$(kubectl get nodes -o jsonpath='{range .items[*]}{.status.allocatable.nvidia\.com/gpu}{"\n"}{end}' | awk '{s+=$1} END{print s+0}')"
if [ "$GPUS" -gt 0 ]; then ok "virtual GPUs advertised: $GPUS"; else bad "virtual GPUs advertised: $GPUS"; fi

echo "==> Isolation test: two pods on the GPU, asking 2000 MiB and 3000 MiB"
kubectl delete pod hami-test-a hami-test-b --ignore-not-found >/dev/null 2>&1
run_test_pod() {   # args: pod name, VRAM in MiB, GPU cores in percent
  kubectl apply -f - >/dev/null <<EOF
apiVersion: v1
kind: Pod
metadata:
  name: $1
spec:
  restartPolicy: Never
  schedulerName: hami-scheduler
  containers:
  - name: cuda
    image: $TEST_IMAGE
    command: ["nvidia-smi", "--query-gpu=memory.total", "--format=csv,noheader,nounits"]
    resources:
      limits:
        nvidia.com/gpu: 1
        nvidia.com/gpumem: $2
        nvidia.com/gpucores: $3
EOF
}
run_test_pod hami-test-a 2000 30
run_test_pod hami-test-b 3000 60
# Wait until each pod is Succeeded or Failed (max 300 s); a Failed pod must not wait out the timeout
for p in hami-test-a hami-test-b; do
  PHASE=""
  for _ in $(seq 1 60); do
    PHASE="$(kubectl get pod "$p" -o jsonpath='{.status.phase}' 2>/dev/null)"
    if [ "$PHASE" = "Succeeded" ] || [ "$PHASE" = "Failed" ]; then break; fi
    sleep 5
  done
  [ "$PHASE" = "Succeeded" ] || echo "pod $p ended in phase: ${PHASE:-unknown}"
done
# nvidia-smi prints the number first; the HAMi library may print extra log lines after it, so take the first numeric line.
A="$(kubectl logs hami-test-a 2>/dev/null | tr -d '\r' | grep -m1 -E '^[0-9]+$')"
B="$(kubectl logs hami-test-b 2>/dev/null | tr -d '\r' | grep -m1 -E '^[0-9]+$')"
if [ "$A" = "2000" ]; then ok "pod A sees 2000 MiB"; else bad "pod A sees 2000 MiB (got: ${A:-nothing})"; fi
if [ "$B" = "3000" ]; then ok "pod B sees 3000 MiB"; else bad "pod B sees 3000 MiB (got: ${B:-nothing})"; fi
kubectl delete pod hami-test-a hami-test-b --ignore-not-found >/dev/null 2>&1

exit "$FAIL"
