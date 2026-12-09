#!/usr/bin/env python3
"""Turn `terraform show -json` into GitLab's terraform report format
({"create": n, "update": n, "delete": n}) so the MR widget shows the counts.
Also fails loudly if a plan would destroy anything tagged as stateful."""
import json
import sys

plan = json.load(sys.stdin)
counts = {"create": 0, "update": 0, "delete": 0}
dangerous = []

for rc in plan.get("resource_changes", []):
    actions = rc["change"]["actions"]
    if actions == ["create"]:
        counts["create"] += 1
    elif actions == ["update"]:
        counts["update"] += 1
    elif "delete" in actions:
        counts["delete"] += 1
        addr = rc["address"]
        if any(k in addr for k in ("pg", "vault", "etcd", "storage_account", "key_vault")):
            dangerous.append(addr)

json.dump(counts, sys.stdout)
if dangerous:
    print("\nREFUSING: plan destroys/replaces stateful resources:\n  " + "\n  ".join(dangerous), file=sys.stderr)
    sys.exit(2)
