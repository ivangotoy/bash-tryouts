#!/usr/bin/env bash
# tests/lib.sh patched: every sed expression must change the copy. An
# expression that matches nothing (the script's hard coded path changed)
# fails, also when the other expressions did change something, so a test
# never runs a script against a real system path.
. "$(dirname "$0")/lib.sh"

mkdir -p "$WORK/repo"
printf '#!/usr/bin/env zsh\nlog="/var/log/example.log"\nstate="/var/lib/example"\n' > "$WORK/repo/example.sh"

out="$(REPO="$WORK/repo" patched example.sh 's|/var/log/example.log|/scratch/example.log|' 's|/var/lib/example|/scratch/state|' 2>&1)"
rc=$?
check "every expression matches: status 0 (got $rc)" test "$rc" -eq 0
check 'every expression matches: both paths rewritten' \
	test "$(tail -n 2 "$out" 2>/dev/null)" = "$(printf 'log="/scratch/example.log"\nstate="/scratch/state"')"

out="$(REPO="$WORK/repo" patched example.sh 's|/var/log/example.log|/scratch/example.log|' 's|/var/lib/gone|/scratch/state|' 2>&1)"
rc=$?
check "one expression matches nothing: status 1 (got $rc)" test "$rc" -eq 1
check 'one expression matches nothing: it is named' grep -q 'patched: s|/var/lib/gone|/scratch/state| changed nothing' <<< "$out"

out="$(REPO="$WORK/repo" patched example.sh 's|/var/lib/gone|/scratch/state|' 2>&1)"
rc=$?
check "the only expression matches nothing: status 1 (got $rc)" test "$rc" -eq 1

done_testing
