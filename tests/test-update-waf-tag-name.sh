#!/usr/bin/env bash
# cron/UPDATE-WAF-CORERULESETS-CRONJOB with CRS_FOLLOW=tags, against real
# git tag objects (a local "remote"; only git verify-tag is stubbed and
# accepts every tag, the way a good signature does): git verify-tag checks
# the signature, not the name, so the tag object must name the same tag as
# its ref. An older signed release published under a newer vX.Y.Z ref name
# is not checked out.
GIT_BIN="$(command -v git)"
. "$(dirname "$0")/lib.sh"
[[ -n "$GIT_BIN" ]] || skip 'git not installed'

remote="$WORK/remote.git"
repo="$WORK/coreruleset"
logfile="$WORK/coreruleset-updates.txt"
mkdir -p "$WORK/home" "$WORK/log"
export HOME="$WORK/home" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
export GIT_AUTHOR_NAME=Example GIT_AUTHOR_EMAIL=example@example.invalid
export GIT_COMMITTER_NAME=Example GIT_COMMITTER_EMAIL=example@example.invalid
g() { "$GIT_BIN" "$@" > /dev/null 2>&1; }

# Remote: v3.3.5 on its own branch (an old release line, not an ancestor of
# v4), v4.31.0 and v4.32.0 on main.
g init -q -b main "$WORK/src"
g -C "$WORK/src" commit -q --allow-empty -m root
g -C "$WORK/src" checkout -q -b v3
g -C "$WORK/src" commit -q --allow-empty -m 'old release'
g -C "$WORK/src" tag -a -m v3.3.5 v3.3.5
g -C "$WORK/src" checkout -q main
g -C "$WORK/src" commit -q --allow-empty -m 'release 4.31'
g -C "$WORK/src" tag -a -m v4.31.0 v4.31.0
g clone -q --bare "$WORK/src" "$remote"
# The checkout runs the release v4.31.0.
g clone -q "$remote" "$repo"
g -C "$repo" checkout -q --detach refs/tags/v4.31.0
v431="$("$GIT_BIN" -C "$repo" rev-parse HEAD)"
v335="$("$GIT_BIN" -C "$remote" rev-parse refs/tags/v3.3.5)"
[[ -n "$v431" && -n "$v335" ]] || { not_ok 'fixture repositories created'; done_testing; }

script="$(patched cron/UPDATE-WAF-CORERULESETS-CRONJOB \
	"s|^repo=\"/etc/nginx/modsec/coreruleset/\"|repo=\"$repo/\"|" \
	"s|^logfile=\"/var/log/coreruleset-updates.log\"|logfile=\"$logfile\"|" \
	"s|\"/home/\$USER/alerter/coreruleset-updates\"|\"$WORK/oldhome/alerter/coreruleset-updates\"|")" || exit 1

stub git '[[ "$1" == verify-tag ]] && { printf "%s\n" "$*" >> "$LOG/verify"; exit 0; }
exec "'"$GIT_BIN"'" "$@"'
stub timeout 'shift; exec "'"$TIMEOUT_BIN"'" 10 "$@"'
stub sync 'exit 0'
stub systemctl 'printf "%s\n" "$*" >> "$LOG/systemctl"'

run_tags() {
	rm -f "$logfile" "$WORK/log/systemctl" "$WORK/log/verify"
	LOG="$WORK/log" CRS_FOLLOW=tags "$ZSH_BIN" "$script" > "$WORK/out" 2>&1
}
head_is() { [[ "$("$GIT_BIN" -C "$repo" rev-parse HEAD)" == "$1" ]]; }

# The signed tag object of v3.3.5 published again as refs/tags/v9.0.0.
g -C "$remote" update-ref refs/tags/v9.0.0 "$v335"
run_tags
rc=$?
check "replayed old tag under a newer name: exit 1 (got $rc)" test "$rc" -eq 1
check 'replayed old tag under a newer name: HEAD stays at v4.31.0' head_is "$v431"
check 'replayed old tag under a newer name: no nginx reload' test ! -e "$WORK/log/systemctl"
check 'replayed old tag under a newer name: signature checked, then refused for its name' \
	bash -c '[[ "$(cat "$1")" == "verify-tag v9.0.0" ]] && grep -q "Release tag v9.0.0 is not a tag object named v9.0.0" "$2" &&
		grep -q "v9.0.0 .* is not a tag object named v9.0.0" "$3"' _ "$WORK/log/verify" "$logfile" "$WORK/out"
g -C "$remote" update-ref -d refs/tags/v9.0.0
g -C "$repo" tag -d v9.0.0

# A lightweight tag has no tag object (no name, no signature): refused too.
g -C "$remote" tag v9.1.0 "$("$GIT_BIN" -C "$remote" rev-parse 'refs/tags/v3.3.5^{commit}')"
run_tags
rc=$?
check "lightweight tag: exit 1 (got $rc)" test "$rc" -eq 1
check 'lightweight tag: HEAD stays at v4.31.0' head_is "$v431"
check 'lightweight tag: refused for having no tag object' \
	bash -c '[[ "$(cat "$1")" == "verify-tag v9.1.0" ]] && grep -q "Release tag v9.1.0 is not a tag object named v9.1.0" "$2"' _ "$WORK/log/verify" "$logfile"
g -C "$remote" tag -d v9.1.0
g -C "$repo" tag -d v9.1.0

# A real new release whose tag object names itself: checked out, reloaded.
g -C "$WORK/src" commit -q --allow-empty -m 'release 4.32'
g -C "$WORK/src" tag -a -m v4.32.0 v4.32.0
g -C "$WORK/src" push -q "$remote" main refs/tags/v4.32.0
v432="$("$GIT_BIN" -C "$remote" rev-parse 'refs/tags/v4.32.0^{commit}')"
run_tags
rc=$?
check "new release v4.32.0: exit 0 (got $rc, out: $(head -c 200 "$WORK/out"))" test "$rc" -eq 0
check 'new release v4.32.0: verified and checked out' \
	bash -c '[[ "$(cat "$1")" == "verify-tag v4.32.0" ]]' _ "$WORK/log/verify"
check 'new release v4.32.0: HEAD is v4.32.0' head_is "$v432"
check 'new release v4.32.0: nginx reloaded' grep -qx 'reload nginx' "$WORK/log/systemctl"

done_testing
