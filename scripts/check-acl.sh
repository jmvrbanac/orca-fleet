#!/usr/bin/env bash
# Usage: scripts/check-acl.sh [--strict] [policy.hujson]   (default: <fleet>/policy.hujson; fleet = $FLEET_DIR, ./fleet, else ./examples)
# --strict also fails while the you@example.com placeholder login is still in the policy.
# Local CONVENIENCE evaluator for the policy's embedded `tests` block. Needs bash, awk, jq only.
# Subset of Tailscale semantics: tag/group/user/autogroup:member sources, `<tag|group|*>:<ports>`
# destinations, default deny. Tailscale's own `tests` evaluation at apply time is authoritative.
# Exit 0 when every test passes and every referenced tag/group is defined.
set -u
repo="$(cd "$(dirname "$0")/.." && pwd)"
strict=0
[ "${1:-}" = "--strict" ] && { strict=1; shift; }
. "$repo/scripts/fleet-dir.sh"; resolve_fleet_dir || exit 1
policy="${1:-$FLEET/policy.hujson}"
[ -f "$policy" ] || { echo "FAIL: $policy not found" >&2; exit 1; }

# HuJSON -> JSON: drop // and /* */ comments (string-aware) and trailing commas.
strip() {
  awk 'BEGIN{RS="\001"; ORS=""} {
    s=$0; n=length(s); instr=0; pend=0; out=""
    for(i=1;i<=n;i++){
      c=substr(s,i,1); d=substr(s,i+1,1)
      if(instr){ out=out c; if(c=="\\"){ i++; out=out substr(s,i,1) } else if(c=="\"") instr=0; continue }
      if(c=="/" && d=="/"){ while(i<=n && substr(s,i,1)!="\n") i++; out=out "\n"; continue }
      if(c=="/" && d=="*"){ i+=2; while(i<=n && !(substr(s,i,1)=="*" && substr(s,i+1,1)=="/")) i++; i++; out=out " "; continue }
      if(c==","){ pend=1; continue }
      if(c ~ /[ \t\r\n]/){ out=out c; continue }
      if(pend){ if(c!="}" && c!="]") out=out ","; pend=0 }
      if(c=="\"") instr=1
      out=out c
    }
    print out }' "$1"
}
json=$(strip "$policy") && jq -e . >/dev/null 2>&1 <<<"$json" || { echo "FAIL: policy is not valid HuJSON" >&2; exit 1; }

fail=0
bad() { echo "FAIL: $*" >&2; fail=1; }

if [ "$strict" = 1 ] && grep -q "you@example\.com" "$policy"; then
  bad "placeholder you@example.com is still in $policy; replace it with your own Tailscale login (docs/acl.md)"
fi

# Undefined references (tags need a tagOwners entry, groups a groups entry).
refs=$(jq -r '[(.acls // [])[] | (.src[]?, .dst[]?)] + [(.tests // [])[] | (.src, (.accept // [])[], (.deny // [])[])] | .[]' <<<"$json")
while IFS= read -r r; do
  [ -n "$r" ] || continue
  case "$r" in
    tag:*) t="tag:$(cut -d: -f2 <<<"$r")"; jq -e --arg t "$t" '(.tagOwners // {}) | has($t)' <<<"$json" >/dev/null 2>&1 || bad "undefined tag: $t (in '$r')" ;;
    group:*) g="group:$(cut -d: -f2 <<<"$r")"; jq -e --arg g "$g" '(.groups // {}) | has($g)' <<<"$json" >/dev/null 2>&1 || bad "undefined group: $g (in '$r')" ;;
  esac
done < <(sort -u <<<"$refs")

# Does port spec ($1: "*", "22", "80,443", "1000-2000") include port $2?
port_in() {
  local spec="$1" p="$2" part parts
  [ "$spec" = "*" ] && return 0
  IFS=, read -ra parts <<<"$spec"
  for part in "${parts[@]}"; do
    case "$part" in
      *-*) [ "$p" -ge "${part%-*}" ] && [ "$p" -le "${part#*-}" ] && return 0 ;;
      "$p") return 0 ;;
    esac
  done
  return 1
}
# Does an ACL src entry ($1) cover test src ($2)?
src_match() {
  local a="$1" s="$2"
  [ "$a" = "*" ] && return 0
  [ "$a" = "$s" ] && return 0
  if [ "$a" = "autogroup:member" ]; then case "$s" in tag:*) return 1 ;; *) return 0 ;; esac; fi
  case "$a" in group:*) jq -e --arg g "$a" --arg s "$s" '(.groups[$g] // []) | index($s)' <<<"$json" >/dev/null 2>&1 && return 0 ;; esac
  return 1
}
# allowed SRC DST:PORT -> 0 if some acl rule accepts (default deny)
allowed() {
  local s="$1" host="${2%:*}" p="${2##*:}" n i a dd srcok
  n=$(jq '(.acls // []) | length' <<<"$json")
  for ((i=0;i<n;i++)); do
    [ "$(jq -r ".acls[$i].action" <<<"$json")" = "accept" ] || continue
    srcok=1
    while IFS= read -r a; do src_match "$a" "$s" && srcok=0; done < <(jq -r ".acls[$i].src[]" <<<"$json")
    [ $srcok -eq 0 ] || continue
    while IFS= read -r dd; do
      [ "${dd%:*}" = "$host" ] || [ "${dd%:*}" = "*" ] || continue
      port_in "${dd##*:}" "$p" && return 0
    done < <(jq -r ".acls[$i].dst[]" <<<"$json")
  done
  return 1
}

ntests=$(jq '(.tests // []) | length' <<<"$json")
[ "$ntests" -gt 0 ] || bad "policy has no tests block"
pass=0; total=0
for ((t=0;t<ntests;t++)); do
  src=$(jq -r ".tests[$t].src" <<<"$json")
  jq -e ".tests[$t] | ((.accept // []) + (.deny // [])) | length > 0" <<<"$json" >/dev/null || bad "tests entry $t ($src) has neither accept nor deny"
  while IFS= read -r d; do
    [ -n "$d" ] || continue; total=$((total+1))
    if allowed "$src" "$d"; then pass=$((pass+1)); else bad "expected accept: $src -> $d"; fi
  done < <(jq -r ".tests[$t].accept[]?" <<<"$json")
  while IFS= read -r d; do
    [ -n "$d" ] || continue; total=$((total+1))
    if allowed "$src" "$d"; then bad "expected deny: $src -> $d"; else pass=$((pass+1)); fi
  done < <(jq -r ".tests[$t].deny[]?" <<<"$json")
done
echo "check-acl: $pass/$total test cases passed"
if [ $fail -eq 0 ]; then echo "OK"; else echo "FAILED" >&2; fi
exit $fail
