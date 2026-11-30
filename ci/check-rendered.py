#!/usr/bin/env python3
"""Assert the properties of the rendered manifests that this sample depends on.

Usage: python3 ci/check-rendered.py <gpu-operator.yaml> <hami.yaml> <k8s-version>
"""
import re
import sys

import yaml

gpu_file, hami_file, k8s = sys.argv[1:4]
errors = []


def check(cond, msg):
    print(("ok    " if cond else "FAIL  ") + msg)
    if not cond:
        errors.append(msg)


gpu_text = open(gpu_file).read()
hami_text = open(hami_file).read()

# No mirror registry in China may remain in either chart
for name, text in (("gpu-operator", gpu_text), ("hami", hami_text)):
    check("aliyuncs" not in text.lower(), f"{name}: no Aliyun registry in rendered manifest")

# kube-scheduler image comes from the upstream registry with the cluster version as tag
check(
    f"image: registry.k8s.io/kube-scheduler:{k8s}" in hami_text,
    f"hami: kube-scheduler image is registry.k8s.io/kube-scheduler:{k8s}",
)

# Operator ClusterPolicy: device plugin and MIG manager off, driver auto-upgrade off, toolkit on
docs = [d for d in yaml.safe_load_all(gpu_text) if d]
policies = [d for d in docs if d.get("kind") == "ClusterPolicy"]
check(len(policies) == 1, "gpu-operator: exactly one ClusterPolicy rendered")
if policies:
    spec = policies[0]["spec"]
    check(spec["devicePlugin"]["enabled"] is False, "ClusterPolicy: devicePlugin.enabled is false")
    check(spec["migManager"]["enabled"] is False, "ClusterPolicy: migManager.enabled is false")
    check(spec["driver"]["enabled"] is True, "ClusterPolicy: driver.enabled is true")
    check(spec["driver"]["upgradePolicy"]["autoUpgrade"] is False, "ClusterPolicy: driver autoUpgrade is false")
    check(spec["toolkit"]["enabled"] is True, "ClusterPolicy: toolkit.enabled is true")
    check(spec["cdi"]["enabled"] is True, "ClusterPolicy: cdi.enabled is true")
    env = {e["name"]: e["value"] for e in spec["toolkit"].get("env", [])}
    check(env.get("CONTAINERD_RUNTIME_CLASS") == "nvidia", "ClusterPolicy: toolkit registers runtime class nvidia")

# No operator-managed device plugin workload may exist
check(
    not any(d.get("kind") == "DaemonSet" and "device-plugin" in d["metadata"]["name"] for d in docs),
    "gpu-operator: no device-plugin DaemonSet rendered",
)

# NFD must label NVIDIA PCI devices with feature.node.kubernetes.io/pci-10de.present:
# that label needs the pci source to whitelist display/3D classes and label by vendor only.
m = re.search(r"deviceClassWhitelist:(.*?)deviceLabelFields:(.*?)(?:\n[^\s-]|\n---|\Z)", gpu_text, re.S)
check(m is not None, "NFD: pci source config found in rendered operator chart")
if m:
    classes, fields = m.group(1), m.group(2)
    check('"0300"' in classes and '"0302"' in classes, "NFD: pci classes 0300 and 0302 whitelisted")
    check(re.search(r"^\s*-\s*vendor\s*$", fields, re.M) is not None and "device" not in fields,
          "NFD: pci labels use vendor only (gives pci-10de.present)")

# The HAMi device plugin must run only on nodes labelled gpu=true and use the nvidia runtime class
hami_docs = [d for d in yaml.safe_load_all(hami_text) if d]
plugins = [d for d in hami_docs if d.get("kind") == "DaemonSet" and "device-plugin" in d["metadata"]["name"]]
check(len(plugins) == 1, "hami: one device-plugin DaemonSet rendered")
if plugins:
    pod = plugins[0]["spec"]["template"]["spec"]
    check(pod.get("nodeSelector", {}).get("gpu") == "true", "hami: device plugin nodeSelector gpu=true")
    check(pod.get("runtimeClassName") == "nvidia", "hami: device plugin runtimeClassName nvidia")

sys.exit(1 if errors else 0)
