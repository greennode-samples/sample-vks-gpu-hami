#!/usr/bin/env bash
# Unit test for parse_k8s_version in lib.sh (no cluster needed).
set -u
cd "$(dirname "$0")/.." || exit 1
# shellcheck disable=SC1091
. ./lib.sh
FAIL=0
expect() {   # expected output, JSON input
  local got
  got="$(printf '%s' "$2" | parse_k8s_version)"
  if [ "$got" = "$1" ]; then echo "ok    '$1'"; else echo "FAIL  expected '$1' got '$got'"; FAIL=1; fi
}
expect_server() {   # expected output, `kubectl version -o json` input (client block comes first)
  local got
  got="$(printf '%s' "$2" | select_server_version | parse_k8s_version)"
  if [ "$got" = "$1" ]; then echo "ok    server '$1'"; else echo "FAIL  server expected '$1' got '$got'"; FAIL=1; fi
}
expect_error() {   # JSON input that must be rejected
  if printf '%s' "$1" | parse_k8s_version >/dev/null; then echo "FAIL  accepted bad input"; FAIL=1; else echo "ok    rejected bad input"; fi
}
expect v1.32.9 '{
  "major": "1",
  "gitVersion": "v1.32.9",
  "goVersion": "go1.23.12"
}'
expect v1.32.9 '{"gitVersion": "v1.32.9-vks.1"}'
expect v1.31.4 '{"gitVersion": "v1.31.4+k3s1"}'
expect v1.30.0 '{"gitVersion":"v1.30.0-eks-abc"}'
expect_error '{"major": "1"}'
expect_error '{"gitVersion": "v1.32"}'
expect_error ''
expect_server v1.32.9 '{
  "clientVersion": {"gitVersion": "v1.34.1"},
  "serverVersion": {"gitVersion": "v1.32.9-vks.1779266460"}
}'
expect_server v1.31.4 '{"clientVersion": {"gitVersion": "v1.30.0"}, "serverVersion": {"gitVersion": "v1.31.4+k3s1"}}'
exit "$FAIL"
