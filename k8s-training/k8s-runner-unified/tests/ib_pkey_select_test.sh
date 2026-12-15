#!/usr/bin/env bash
# Logic-only unit test for IB training-fabric selection by majority partition key.
# No cluster needed: feeds synthetic (device, pkey) layouts through the same logic
# used in nccl_runner_unified.sh. Run: bash tests/ib_pkey_select_test.sh
set -eo pipefail
pass=0; fail=0
ck(){ if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL $1: got [$2] want [$3]"; fi; }

# Replica of the script's selection logic. Inputs: parallel arrays DEV[] + PKEY[].
# Echoes "FABRIC:<csv>|FIRST:<dev>" on success, "TIE" on a tied top, "ALLKEPT:<csv>"
# on the no-readable-pkey fallback. (Mirrors the script 1:1.)
select_fabric(){
  local -a ACTIVE_DEV_ARR=("${_DEV[@]}") ACTIVE_PKEY_ARR=("${_PKEY[@]}")
  local FABRIC_DEVICES="" READABLE_PKEYS=0 _pk _i
  for _pk in "${ACTIVE_PKEY_ARR[@]}"; do [ -n "$_pk" ] && READABLE_PKEYS=$((READABLE_PKEYS+1)); done
  if [ "$READABLE_PKEYS" -eq 0 ]; then
    local csv; csv=$(IFS=,; echo "${ACTIVE_DEV_ARR[*]:-}"); echo "ALLKEPT:$csv"; return 0
  fi
  local PKEY_COUNTS TOP_COUNT TOP_PKEY SECOND_COUNT
  PKEY_COUNTS=$(for _pk in "${ACTIVE_PKEY_ARR[@]}"; do [ -n "$_pk" ] && echo "$_pk"; done | sort | uniq -c | sort -rn)
  TOP_COUNT=$(echo "$PKEY_COUNTS" | awk 'NR==1{print $1}')
  TOP_PKEY=$(echo "$PKEY_COUNTS" | awk 'NR==1{print $2}')
  SECOND_COUNT=$(echo "$PKEY_COUNTS" | awk 'NR==2{print $1}')
  if [ -n "$SECOND_COUNT" ] && [ "$TOP_COUNT" -eq "$SECOND_COUNT" ]; then echo "TIE"; return 0; fi
  for _i in "${!ACTIVE_DEV_ARR[@]}"; do
    [ "${ACTIVE_PKEY_ARR[$_i]}" = "$TOP_PKEY" ] && FABRIC_DEVICES="${FABRIC_DEVICES}${FABRIC_DEVICES:+,}${ACTIVE_DEV_ARR[$_i]}"
  done
  echo "FABRIC:${FABRIC_DEVICES}|FIRST:$(echo "$FABRIC_DEVICES" | cut -d',' -f1)"
}

echo "--- fixture 1: real B300 (4x 0xffff mgmt + 8x 0x8064 fabric) -> keep the 8 ---"
_DEV=(mlx5_0 mlx5_1 mlx5_2 mlx5_3 mlx5_4 mlx5_5 mlx5_6 mlx5_7 mlx5_8 mlx5_9 mlx5_10 mlx5_11)
_PKEY=(0xffff 0xffff 0xffff 0xffff 0x8064 0x8064 0x8064 0x8064 0x8064 0x8064 0x8064 0x8064)
ck b300 "$(select_fabric)" "FABRIC:mlx5_4,mlx5_5,mlx5_6,mlx5_7,mlx5_8,mlx5_9,mlx5_10,mlx5_11|FIRST:mlx5_4"

echo "--- fixture 2: 3 distinct pkeys (mgmt 2 + storage 3 + fabric 8) -> keep the 8 ---"
_DEV=(m0 m1 s0 s1 s2 f0 f1 f2 f3 f4 f5 f6 f7)
_PKEY=(0xffff 0xffff 0x7fff 0x7fff 0x7fff 0x8064 0x8064 0x8064 0x8064 0x8064 0x8064 0x8064 0x8064)
ck three-pkeys "$(select_fabric)" "FABRIC:f0,f1,f2,f3,f4,f5,f6,f7|FIRST:f0"

echo "--- fixture 3: tied split (6 vs 6) -> FAIL loudly, no guess ---"
_DEV=(a0 a1 a2 a3 a4 a5 b0 b1 b2 b3 b4 b5)
_PKEY=(0xaaaa 0xaaaa 0xaaaa 0xaaaa 0xaaaa 0xaaaa 0xbbbb 0xbbbb 0xbbbb 0xbbbb 0xbbbb 0xbbbb)
ck tie "$(select_fabric)" "TIE"

echo "--- fixture 4: all one pkey (H200 normal) -> keep all, no regression ---"
_DEV=(mlx5_0 mlx5_1 mlx5_2 mlx5_3 mlx5_4 mlx5_5 mlx5_6 mlx5_7)
_PKEY=(0x8064 0x8064 0x8064 0x8064 0x8064 0x8064 0x8064 0x8064)
ck h200-allone "$(select_fabric)" "FABRIC:mlx5_0,mlx5_1,mlx5_2,mlx5_3,mlx5_4,mlx5_5,mlx5_6,mlx5_7|FIRST:mlx5_0"

echo "--- fixture 5: single device -> keep it ---"
_DEV=(mlx5_0); _PKEY=(0x8064)
ck single "$(select_fabric)" "FABRIC:mlx5_0|FIRST:mlx5_0"

echo "--- fixture 6: no pkey readable at all -> fallback keep all ---"
_DEV=(mlx5_0 mlx5_1); _PKEY=("" "")
ck no-pkey "$(select_fabric)" "ALLKEPT:mlx5_0,mlx5_1"

echo "--- fixture 7: some unreadable -> majority among readable, drop unreadable ---"
_DEV=(mlx5_0 mlx5_1 mlx5_2 mlx5_3); _PKEY=("" 0x8064 0x8064 0xffff)
ck some-unreadable "$(select_fabric)" "FABRIC:mlx5_1,mlx5_2|FIRST:mlx5_1"

echo "--- fixture 8: clear majority 7 vs 6 (not a tie) -> keep the 7 ---"
_DEV=(f0 f1 f2 f3 f4 f5 f6 g0 g1 g2 g3 g4 g5)
_PKEY=(0x8064 0x8064 0x8064 0x8064 0x8064 0x8064 0x8064 0xffff 0xffff 0xffff 0xffff 0xffff 0xffff)
ck seven-vs-six "$(select_fabric)" "FABRIC:f0,f1,f2,f3,f4,f5,f6|FIRST:f0"

echo "PASS=$pass FAIL=$fail"; [ "$fail" -eq 0 ]
