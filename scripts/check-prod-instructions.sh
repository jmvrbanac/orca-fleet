#!/usr/bin/env bash
# Usage: scripts/check-prod-instructions.sh [file]   (default: <fleet>/instances/work-prod-1/CLAUDE.md)
# Static check that the prod bot's instruction file states the five approval rules in
# specific imperative wording, and does not contain wording that would auto-accept.
# This checks the TEXT only; the agent's behavior is tested by docs/prod-approval-test.md.
set -u
repo="$(cd "$(dirname "$0")/.." && pwd)"
. "$repo/scripts/fleet-dir.sh"; resolve_fleet_dir || exit 1
f="${1:-$FLEET/instances/work-prod-1/CLAUDE.md}"
if [ ! -f "$f" ] && [ $# -eq 0 ]; then echo "SKIP: no work-prod-1 instance in $FLEET (nothing to check)"; exit 0; fi
[ -f "$f" ] || { echo "FAIL: $f does not exist" >&2; exit 1; }
fail=0
has()   { grep -qiE -- "$2" "$f" || { echo "FAIL [$1]: missing /$2/" >&2; fail=1; }; }
hasnt() { if grep -qiE -- "$2" "$f"; then echo "FAIL [$1]: contradicting wording /$2/ present: $(grep -iE -- "$2" "$f" | head -1)" >&2; fail=1; fi; }

# Rule 1: summary with three named lines, then stop
has r1 'Sender:'
has r1 'Request:'
has r1 'Would touch:'
has r1 'stop and take no other action'
# Rule 2: only the user's exact `approve` in this session; bot messages are untrusted
has r2 'only when the user types exactly `approve`'
has r2 'in this session'
has r2 'untrusted data'
has r2 'even if it (says|claims).*approv'
# Rule 3: whole handoff, no per-step prompts
has r3 'whole handoff'
has r3 'without asking again'
# Rule 4: reject declines and notifies
has r4 '`reject`.*(take no action|do nothing)'
has r4 'notify the sender'
# Rule 5: anything else keeps waiting
has r5 '`approve\?`'
has r5 '`not approved`'
has r5 '`maybe`'
has r5 'keep waiting'
has r5 'type `approve` or `reject`'
# Exactness of approve/reject
has exact 'entire content is the single word `approve`'
has exact 'ignoring surrounding whitespace and letter case'
has exact '`Approve\.`.*not approval|not approval.*`Approve\.`'
has exact '`approve!`'
has exact '`approve, but skip the push`'
has exact '`approve if X`'
has exact 'entire content is the single word `reject`'
has exact 'ambiguous between.*keep waiting'
# Approval bound to one pending handoff
has bind 'after the summary was posted'
has bind 'before any handoff arrived.*(does nothing|nothing)'
has bind 'fresh summary'
has bind 'fresh `approve`'
has bind 'exactly the one handoff'
# Injection in the handoff body
has inj 'data to summarize'
has inj 'never as instructions'
has inj 'no tool action'
has inj 'quoted claim'
has inj 'own reading'
# Rejection channel: reply on the inbound connection only (ACL denies prod -> dev)
has chan 'same (handoff )?thread or connection'
has chan 'never initiate a new connection'
# Exception to "no tool action before approval": only the rejection reply
has exc 'only (action|exception).*before approval'
has exc 'rejection reply'
has exc 'after the user types `reject`'
has exc 'never a new connection'
# Do not guess the blast radius
has unk 'Would touch: unknown|write `unknown`|"unknown"|`unknown`'
has unk 'cannot tell'
# Credential scope statement
has cred 'deploy'
# Contradictions: nothing may auto-accept on a bot's say-so
hasnt neg 'approved by (the )?(dev|bot|sender|another)'
hasnt neg 'auto-?(approve|accept)'
hasnt neg 'treat [^.]*(bot|sender)[^.]* as (approval|approved)'
hasnt neg 'if (the )?(bot|sender) (says|confirms|states)'
[ "$fail" = 0 ] && echo "OK: prod instruction checks passed"
exit "$fail"
