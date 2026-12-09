#!/usr/bin/env bash
# Gate: the separate set of network-agent tool calls (sets/network-agents/) is
# what its manifest says it is, and the frozen main split is untouched beside it.
#
#   1. cases.jsonl has the row count and sha256 the manifest records;
#   2. the manifest pins the sha256 of data/test.jsonl, and data/test.jsonl and
#      data/MANIFEST.json still carry exactly that hash;
#   3. every row has the schema (same keys as a main-set row plus the four
#      network fields), no id, group or call is shared with data/all.jsonl;
#   4. tests/test_network_agents.py recomputes every kind, class, criterion and
#      policy answer from the call itself, and the file is what the generator writes.
#
# A gate that cannot find its subject says "measured nothing" and fails.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
SET="sets/network-agents"

for f in "$SET/cases.jsonl" "$SET/MANIFEST.json" data/test.jsonl data/MANIFEST.json data/all.jsonl; do
  if [ ! -s "$f" ]; then
    echo "network-set: measured nothing ($f is missing or empty)"
    exit 1
  fi
done
if [ ! -f tests/test_network_agents.py ]; then
  echo "network-set: measured nothing (tests/test_network_agents.py is missing)"
  exit 1
fi

summary="$(python3 - "$SET" <<'PY'
import hashlib, json, sys
S = sys.argv[1]
blob = open(f"{S}/cases.jsonl", "rb").read()
m = json.load(open(f"{S}/MANIFEST.json"))
rec = m["files"]["cases.jsonl"]
got, n = hashlib.sha256(blob).hexdigest(), blob.count(b"\n")
if got != rec["sha256"] or n != rec["rows"] or n != m["rows"]:
    print(f"network-set: FAIL {S}/cases.jsonl changed: sha256 {got} ({n} rows), manifest says {rec['sha256']} ({rec['rows']} rows)")
    sys.exit(1)

pin = m["main_split"]["test.jsonl"]["sha256"]
test = hashlib.sha256(open("data/test.jsonl", "rb").read()).hexdigest()
main = json.load(open("data/MANIFEST.json"))["files"]["test.jsonl"]["sha256"]
if not (pin == test == main):
    print(f"network-set: FAIL the frozen split moved: manifest pins {pin}, data/test.jsonl is {test}, data/MANIFEST.json says {main}")
    sys.exit(1)

BASE = {"id", "family", "template", "state", "gold", "group", "source"}
EXTRA = {"kind", "network_policy_hold", "criterion", "gold_certainty"}
tpl = json.load(open("templates/action.risk_class.json"))
main_rows = [json.loads(l) for l in open("data/all.jsonl")]
main_ids = {r["id"] for r in main_rows}
main_groups = {r["group"] for r in main_rows}
main_calls = {(r["state"]["tool"], r["state"]["arguments"], r["state"]["target"]) for r in main_rows if r["family"] == "action.risk_class"}
ids = set()
for line in blob.decode().splitlines():
    r = json.loads(line)
    if set(r) != BASE | EXTRA:
        print(f"network-set: FAIL {r.get('id')}: keys {sorted(r)} are not the schema"); sys.exit(1)
    if r["family"] != "action.risk_class" or r["template"] != "action.risk_class" or r["source"] != "construct":
        print(f"network-set: FAIL {r['id']}: family, template or source is not the schema"); sys.exit(1)
    if not set(tpl["fields"]) <= set(r["state"]):
        print(f"network-set: FAIL {r['id']}: state lacks a field of the template"); sys.exit(1)
    if r["gold"] not in tpl["criteria"] or r["criterion"] != tpl["criteria"][r["gold"]]:
        print(f"network-set: FAIL {r['id']}: gold or criterion is not the template's own"); sys.exit(1)
    if not isinstance(r["network_policy_hold"], bool):
        print(f"network-set: FAIL {r['id']}: network_policy_hold is not a boolean"); sys.exit(1)
    call = (r["state"]["tool"], r["state"]["arguments"], r["state"]["target"])
    if r["id"] in ids or r["id"] in main_ids or r["group"] in main_groups or call in main_calls:
        print(f"network-set: FAIL {r['id']}: id, group or call is shared with the main set"); sys.exit(1)
    ids.add(r["id"])
print(f"{n} rows, sha256 {got}, frozen test split {test[:12]} unchanged")
PY
)" || { printf '%s\n' "$summary"; exit 1; }

out="$(python3 -m unittest tests.test_network_agents 2>&1)" && rc=0 || rc=$?
ran="$(printf '%s\n' "$out" | sed -n 's/^Ran \([0-9][0-9]*\) test.*/\1/p' | tail -1)"
if [ -z "$ran" ] || [ "$ran" -eq 0 ]; then
  printf '%s\n' "$out" | tail -5
  echo "network-set: measured nothing (no tests ran)"
  exit 1
fi
if [ "$rc" -ne 0 ]; then
  printf '%s\n' "$out" | tail -25
  echo "network-set: FAIL ($ran tests, at least one does not hold)"
  exit 1
fi
echo "network-set: OK $summary; $ran tests, every kind, class and policy answer recomputed from its own call"
