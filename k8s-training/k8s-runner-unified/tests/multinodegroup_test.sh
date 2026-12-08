#!/usr/bin/env bash
# Logic-only unit test for multi-nodegroup support in nccl_runner_unified.sh.
# No cluster needed: it replicates the parse/selector logic and mocks `kubectl`.
# Run: bash tests/multinodegroup_test.sh
set -eo pipefail
pass=0; fail=0
ck(){ if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL $1: got [$2] want [$3]"; fi; }

# --- parse logic, identical to the script: NODE_GROUP_ID -> list + affinity values ---
parse(){ local NODE_GROUP_ID="$1" _ng; NODE_GROUP_IDS=(); NODE_GROUP_VALUES=""
  for _ng in ${NODE_GROUP_ID//,/ }; do [ -n "$_ng" ] && NODE_GROUP_IDS+=("$_ng"); done
  for _ng in "${NODE_GROUP_IDS[@]}"; do NODE_GROUP_VALUES="${NODE_GROUP_VALUES}${NODE_GROUP_VALUES:+, }\"${_ng}\""; done; }

echo "--- parsing: one or more IDs, space/comma, back-compat ---"
parse "grpA";           ck single-count "${#NODE_GROUP_IDS[@]}" 1; ck single-vals "$NODE_GROUP_VALUES" '"grpA"'
parse "grpA grpB";      ck space-count  "${#NODE_GROUP_IDS[@]}" 2; ck space-vals  "$NODE_GROUP_VALUES" '"grpA", "grpB"'
parse "grpA,grpB,grpC"; ck comma-count  "${#NODE_GROUP_IDS[@]}" 3; ck comma-vals  "$NODE_GROUP_VALUES" '"grpA", "grpB", "grpC"'
parse "grpA, grpB";     ck mixed-count  "${#NODE_GROUP_IDS[@]}" 2; ck mixed-vals  "$NODE_GROUP_VALUES" '"grpA", "grpB"'

echo "--- per-group discovery + degenerate input (mock kubectl: grpA=2 nodes, grpB=1, others=0) ---"
kubectl(){ local a id=""; for a in "$@"; do case "$a" in nebius.com/node-group-id=*) id="${a#*=}";; esac; done
  case "$id" in grpA) printf 'n1 True \nn2 True \n';; grpB) printf 'n3 True \n';; *) printf '';; esac; }
discover(){ local -a IDS=("$@") _g; local name ready unsched _ng; NODE_NAMES=()
  for _ng in "${IDS[@]}"; do _g=()
    while read -r name ready unsched; do [ -n "$name" ]||continue; [ "$ready" = True ]||continue; [ "$unsched" = true ]&&continue; _g+=("$name"); done \
      < <(kubectl get nodes -l "nebius.com/node-group-id=$_ng" -o jsonpath='x')
    if [ "${#_g[@]}" -eq 0 ]; then echo "ERR:$_ng"; return 1; fi
    NODE_NAMES+=("${_g[@]}"); done; echo "OK:${#NODE_NAMES[@]}"; }
ck union-2groups    "$(discover grpA grpB)"              OK:3       # combined total across groups
ck single-group     "$(discover grpA)"                   OK:2
ck bad-group-named  "$(discover grpA grpBAD 2>&1 || true)" ERR:grpBAD  # fails loudly naming the bad ID

echo "--- affinity renders to valid YAML (envsubst) ---"
export NODE_GROUP_VALUES='"grpA", "grpB"'
got=$(echo 'values: [${NODE_GROUP_VALUES}]' | envsubst)
ck rendered-flowlist "$got" 'values: ["grpA", "grpB"]'
command -v python3 >/dev/null && python3 -c "import yaml; assert yaml.safe_load('$got')['values']==['grpA','grpB']" && echo "  python yaml parse OK"

echo "PASS=$pass FAIL=$fail"; [ "$fail" -eq 0 ]
