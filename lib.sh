#!/usr/bin/env bash
# Helpers shared by the scripts (sourced, not executed).

# Reads `kubectl version -o json` on stdin and keeps only the serverVersion block
# (no raw API path such as /version: Git Bash on Windows rewrites paths that start with a slash).
select_server_version() {
  awk '/"serverVersion"/{s=1} s'
}

# Reads JSON containing a gitVersion on stdin and prints vX.Y.Z.
# Vendor suffixes are dropped: v1.32.9-vks.1 and v1.31.4+k3s1 become v1.32.9 and v1.31.4.
parse_k8s_version() {
  local v
  v="$(sed -n 's/.*"gitVersion": *"\(v[^"]*\)".*/\1/p' | head -n 1 | sed 's/[-+].*//')"
  [[ "$v" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
  printf '%s\n' "$v"
}
