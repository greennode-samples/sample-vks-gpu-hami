#!/usr/bin/env python3
"""Fail if a key in our values file does not exist in the chart's default values.

Helm silently ignores unknown keys, so a typo or a key removed in a newer chart
version would turn a setting into a no-op. Usage:

    helm show values <chart> --version <v> > defaults.yaml
    python3 ci/check-values-keys.py defaults.yaml values/<file>.yaml [dotted.key ...]

Extra dotted keys (e.g. those passed with --set) are checked too.
Keys under a default that is an empty map or null are free-form and accepted.
List items are not descended into.
"""
import sys

import yaml


def walk(node, prefix=""):
    """Yield (dotted_path, value) for every key in a nested mapping."""
    if isinstance(node, dict):
        for k, v in node.items():
            path = f"{prefix}.{k}" if prefix else str(k)
            yield path, v
            yield from walk(v, path)


def exists(defaults, path):
    cur = defaults
    for part in path.split("."):
        if cur is None or (isinstance(cur, dict) and not cur):
            return True  # free-form map in the chart defaults
        if not isinstance(cur, dict) or part not in cur:
            return False
        cur = cur[part]
    return True


def main():
    defaults_file, values_file, *extra = sys.argv[1:]
    with open(defaults_file) as f:
        defaults = yaml.safe_load(f) or {}
    with open(values_file) as f:
        values = yaml.safe_load(f) or {}
    paths = [p for p, _ in walk(values)] + extra
    missing = [p for p in paths if not exists(defaults, p)]
    for p in paths:
        print(("MISSING  " if p in missing else "ok       ") + p)
    if missing:
        print(f"\n{len(missing)} key(s) not present in {defaults_file}", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
