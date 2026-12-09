#!/usr/bin/env bash
# cron/UPDATE-WAF-CORERULESETS-CRONJOB (on a copy whose repo and log paths
# point to scratch): with CRS_FOLLOW=tags only a release tag that
# git verify-tag accepts is checked out; a failed nginx reload after an update is an error; a
# checkout whose upstream is already in HEAD is not updated; the
# pre-move log ~/alerter/coreruleset-updates is moved into the log once.
. "$(dirname "$0")/lib.sh"

repo="$WORK/coreruleset"
logfile="$WORK/coreruleset-updates.txt"
mkdir -p "$repo" "$WORK/log"
script="$(patched cron/UPDATE-WAF-CORERULESETS-CRONJOB \
	"s|^repo=\"/etc/nginx/modsec/coreruleset/\"|repo=\"$repo/\"|" \
	"s|^logfile=\"/var/log/coreruleset-updates.log\"|logfile=\"$logfile\"|" \
	"s|\"/home/\$USER/alerter/coreruleset-updates\"|\"$WORK/oldhome/alerter/coreruleset-updates\"|")" || exit 1
olddir="$WORK/oldhome/alerter"
oldlog="$olddir/coreruleset-updates"

# git stub: the checkout is one commit behind its upstream origin/main.
# HANG=fetch|pull: that call never ends (a remote that stops answering).
# ANCESTOR_RC: exit status of "merge-base --is-ancestor origin/main HEAD"
# (default 1: behind; 0: up to date or only local commits on top; 128: git
# error); NOUPSTREAM: the branch has no upstream. Every call is logged to
# $LOG/git. Tags mode (CRS_FOLLOW=tags): "tag -l v*" lists $TAGS;
# TAG_ANCESTOR_RC: exit status of "merge-base --is-ancestor refs/tags/..."
# (default 1: HEAD does not contain it); VERIFY_RC: exit status of
# "verify-tag" (default 0: signature good); "for-each-ref" names each tag
# object after its ref (tests/test-update-waf-tag-name.sh covers a mismatch).
stub git 'printf "%s\n" "$*" >> "$LOG/git"
case "$*" in
	"fetch -q"|"pull -q") [[ "$*" == "${HANG:-x} -q" ]] && exec "'"$SLEEP_BIN"'" 30; exit 0 ;;
	"fetch -q --tags") exit 0 ;;
	"tag -l v*") printf "%s\n" $TAGS ;;
	"merge-base --is-ancestor refs/tags/"*" HEAD") exit "${TAG_ANCESTOR_RC:-1}" ;;
	"verify-tag "*) exit "${VERIFY_RC:-0}" ;;
	"for-each-ref --format=%(objecttype) %(tag) refs/tags/"*) t="${@: -1}"; printf "tag %s\n" "${t#refs/tags/}" ;;
	"checkout -q --detach refs/tags/"*) exit 0 ;;
	"merge-base --is-ancestor origin/main HEAD") exit "${ANCESTOR_RC:-1}" ;;
	"rev-parse --abbrev-ref @{upstream}") [[ -n "$NOUPSTREAM" ]] && exit 128; printf "origin/main\n" ;;
	"rev-parse --abbrev-ref HEAD") printf "main\n" ;;
	"rev-parse HEAD") printf "1111111111111111111111111111111111111111\n" ;;
	"rev-parse origin/main") printf "2222222222222222222222222222222222222222\n" ;;
	*) exit 1 ;;
esac'
# timeout stub: the real timeout with 2 seconds instead of the script's limit.
stub timeout 'shift; exec "'"$TIMEOUT_BIN"'" 2 "$@"'
stub sync 'exit 0'
stub systemctl 'printf "%s\n" "$*" >> "$LOG/systemctl"; exit "${RELOAD_RC:-0}"'

run_waf() {
	rm -f "$logfile"
	LOG="$WORK/log" RELOAD_RC="$1" "$ZSH_BIN" "$script" > "$WORK/out" 2>&1
}

run_waf 0
rc=$?
check "update: exit 0 (got $rc)" test "$rc" -eq 0
check 'update: nginx reloaded' grep -qx 'reload nginx' "$WORK/log/systemctl"
check 'update: logged' grep -q 'Coreruleset updated from git' "$logfile"

run_waf 1
rc=$?
check "update, reload fails: exit 1 (got $rc)" test "$rc" -eq 1
check 'update, reload fails: logged as a failure' grep -q 'reload failed' "$logfile"

# Upstream already in HEAD (here HEAD has a local commit on top, its hash
# differs from origin/main): no update, no pull, no reload.
rm -f "$logfile" "$WORK/log/systemctl" "$WORK/log/git"
LOG="$WORK/log" ANCESTOR_RC=0 "$ZSH_BIN" "$script" > "$WORK/out" 2>&1
rc=$?
check "local commits ahead: exit 0 (got $rc)" test "$rc" -eq 0
check 'local commits ahead: logged as no updates' grep -q 'no updates' "$logfile"
check 'local commits ahead: no pull, no reload' \
	test "$(grep -c '^pull' "$WORK/log/git")" = 0 -a ! -e "$WORK/log/systemctl"

# git cannot compare (status 128): an error, no pull, no reload.
rm -f "$logfile" "$WORK/log/systemctl" "$WORK/log/git"
LOG="$WORK/log" ANCESTOR_RC=128 "$ZSH_BIN" "$script" > "$WORK/out" 2>&1
rc=$?
check "git cannot compare: exit 1 (got $rc)" test "$rc" -eq 1
check 'git cannot compare: logged' grep -q 'Could not compare HEAD with origin/main' "$logfile"
check 'git cannot compare: no pull, no reload' \
	test "$(grep -c '^pull' "$WORK/log/git")" = 0 -a ! -e "$WORK/log/systemctl"

# No upstream for the branch: an error that says how to set one, no pull,
# no reload.
rm -f "$logfile" "$WORK/log/systemctl" "$WORK/log/git"
LOG="$WORK/log" NOUPSTREAM=1 "$ZSH_BIN" "$script" > "$WORK/out" 2>&1
rc=$?
check "no upstream: exit 1 (got $rc)" test "$rc" -eq 1
check 'no upstream: logged with the fix' grep -q 'Branch main in .* has no upstream, set one with: git branch -u' "$logfile"
check 'no upstream: no pull, no reload' \
	test "$(grep -c '^pull' "$WORK/log/git")" = 0 -a ! -e "$WORK/log/systemctl"

# CRS_FOLLOW=tags: the newest plain vX.Y.Z tag (by version, not by name;
# no -rc) is checked out only when HEAD does not contain it and
# git verify-tag accepts it; no branch pull in this mode.
tags='v4.9.0 v4.30.0 v4.31.0 v4.32.0-rc1 v3.3.5'
waf_tags() {
	rm -f "$logfile" "$WORK/log/systemctl" "$WORK/log/git"
	env LOG="$WORK/log" CRS_FOLLOW=tags TAGS="$tags" "$@" "$ZSH_BIN" "$script" > "$WORK/out" 2>&1
}
waf_tags
rc=$?
check "tags, verified release: exit 0 (got $rc)" test "$rc" -eq 0
check "tags, verified release: v4.31.0 verified and checked out (git: $(grep -E 'verify|checkout' "$WORK/log/git" | tr '\n' ' '))" \
	test "$(grep -E '^(verify-tag|checkout) ' "$WORK/log/git" | tr '\n' '|')" = 'verify-tag v4.31.0|checkout -q --detach refs/tags/v4.31.0|'
check 'tags, verified release: nginx reloaded, logged' \
	bash -c 'grep -qx "reload nginx" "$1" && grep -q "updated to the signed release v4.31.0" "$2"' _ "$WORK/log/systemctl" "$logfile"
check 'tags, verified release: no branch pull' test "$(grep -c '^pull' "$WORK/log/git")" = 0

waf_tags VERIFY_RC=1
rc=$?
check "tags, signature not verified: exit 1 (got $rc)" test "$rc" -eq 1
check 'tags, signature not verified: no checkout, no pull, no reload' \
	test "$(grep -cE '^(checkout|pull)' "$WORK/log/git")" = 0 -a ! -e "$WORK/log/systemctl"
check 'tags, signature not verified: logged and on stderr' \
	bash -c 'grep -q "Release v4.31.0 is not verified" "$1" && grep -q "not verified by git verify-tag" "$2"' _ "$logfile" "$WORK/out"

waf_tags TAG_ANCESTOR_RC=0
rc=$?
check "tags, HEAD has the newest release: exit 0 (got $rc)" test "$rc" -eq 0
check 'tags, HEAD has the newest release: no checkout, no reload, no updates logged' \
	bash -c '! grep -q "^checkout" "$1" && [[ ! -e "$2" ]] && grep -q "no updates" "$3"' _ "$WORK/log/git" "$WORK/log/systemctl" "$logfile"

tags='v4.32.0-rc1 main-snapshot'
waf_tags
rc=$?
check "tags, no release tag: exit 1 (got $rc)" test "$rc" -eq 1
check 'tags, no release tag: no checkout, no reload' \
	test "$(grep -c '^checkout' "$WORK/log/git")" = 0 -a ! -e "$WORK/log/systemctl"

waf_tags CRS_FOLLOW=release
rc=$?
check "CRS_FOLLOW neither branch nor tags: exit 2 (got $rc)" test "$rc" -eq 2
check 'CRS_FOLLOW neither branch nor tags: nothing fetched' test ! -e "$WORK/log/git"

# A remote that stops answering must not hang the cron job: git fetch and
# git pull run under timeout (the timeout stub gives them 2 seconds).
for hang in fetch pull; do
	rm -f "$logfile" "$WORK/log/systemctl"
	LOG="$WORK/log" HANG="$hang" "$TIMEOUT_BIN" 10 "$ZSH_BIN" "$script" > "$WORK/out" 2>&1
	rc=$?
	check "git $hang hangs: run ends, exit 1 (got $rc)" test "$rc" -eq 1
	check "git $hang hangs: logged as failed, no reload" \
		test "$(grep -c "git $hang failed" "$logfile" 2>/dev/null)" = 1 -a ! -e "$WORK/log/systemctl"
done

# Pre-move log: appended to the log, then removed with its empty directory.
mkdir -p "$olddir"
printf 'Mon Jan  5 03:00:00 UTC 2026 Just another CRONJOB run - no updates!\n\n' > "$oldlog"
cp "$oldlog" "$WORK/old.copy"
run_waf 0
rc=$?
check "old log: update still runs, exit 0 (got $rc)" test "$rc" -eq 0
check 'old log: its lines come first in the log' \
	test "$(head -n 2 "$logfile" 2>/dev/null)" = "$(cat "$WORK/old.copy")"
check 'old log: new entry after it' grep -q 'Coreruleset updated from git' "$logfile"
check 'old log: removed' test ! -e "$oldlog"
check 'old log: empty directory removed' test ! -e "$olddir"

# Second run: nothing left to move, the log just grows by the new entry.
cp "$logfile" "$WORK/log.before"
LOG="$WORK/log" "$ZSH_BIN" "$script" > "$WORK/out" 2>&1
check 'second run: old lines not added again' test "$(grep -c 'Mon Jan  5' "$logfile")" = 1
check 'second run: log only appended to' test "$(head -c "$(stat -c %s "$WORK/log.before")" "$logfile")" = "$(cat "$WORK/log.before")"

# Directory with other files: the old log goes, the directory stays.
mkdir -p "$olddir"
printf 'old\n' > "$oldlog"
: > "$olddir/other"
run_waf 0
check 'old log, other files: directory kept' test -e "$olddir/other" -a ! -e "$oldlog"
rm -rf "$olddir"

# The append fails (full disk): old log kept, warning, update still runs.
mkdir -p "$olddir"
printf 'old\n' > "$oldlog"
rm -f "$WORK/log/systemctl"
LOG="$WORK/log" "$ZSH_BIN" "$(sed "s|^logfile=.*|logfile=/dev/full|" "$script" > "$WORK/full.zsh"; printf '%s\n' "$WORK/full.zsh")" > "$WORK/out" 2>&1
check 'append fails: old log kept' grep -qx old "$oldlog"
check 'append fails: warning printed' grep -q "Could not move $oldlog" "$WORK/out"
check 'append fails: update still ran' grep -qx 'reload nginx' "$WORK/log/systemctl"
rm -rf "$olddir"

# The old log is swapped for a symlink to a root-only file between the
# script's symlink test and its read (cat stub, real cat after the swap):
# the other file must not end up in the log.
stub cat '[[ -n "$SWAP_TO" && -f "$OLDLOG" ]] && "'"$SAFE"'/rm" -f "$OLDLOG" && "'"$SAFE"'/ln" -s "$SWAP_TO" "$OLDLOG"
exec "'"$SAFE"'/cat" "$@"'
mkdir -p "$olddir"
printf 'old\n' > "$oldlog"
printf 'root-only secret line\n' > "$WORK/secret"
rm -f "$logfile"
LOG="$WORK/log" OLDLOG="$oldlog" SWAP_TO="$WORK/secret" "$ZSH_BIN" "$script" > "$WORK/out" 2>&1
rm -f "$STUBS/cat"
check 'old log swapped for a symlink: the other file is not copied into the log' \
	bash -c '! grep -qs "root-only secret line" "$1"' _ "$logfile"
check 'old log swapped for a symlink: the other file is untouched' grep -qx 'root-only secret line' "$WORK/secret"
rm -rf "$olddir"

# Not a regular file (a directory of that name): left alone.
mkdir -p "$oldlog"
run_waf 0
check 'old log is a directory: left alone' test -d "$oldlog"
rm -rf "$olddir"

# The log keeps its newest 1000 lines (trimmed after the write, via a temp
# file and mv; a failed trim leaves the file and no temp file).
stub mv-fail 'exit 1'
log_case() {
	for ((i = 1; i <= $1; i++)); do printf 'old entry %d\n' "$i"; done > "$logfile"
	cp "$logfile" "$WORK/log.before"
	LOG="$WORK/log" "$ZSH_BIN" "$script" > "$WORK/out" 2>&1
}
temps() { count_existing "$WORK"/coreruleset-updates.txt.*; }
log_case 1500
check 'log over limit: exactly 1000 lines' test "$(wc -l < "$logfile")" -eq 1000
check 'log over limit: newest 998 old lines kept' \
	test "$(head -n 998 "$logfile")" = "$(tail -n 998 "$WORK/log.before")"
check 'log over limit: the entry just written ends it' grep -q 'Coreruleset updated from git' <(tail -n 2 "$logfile")
check 'log over limit: no temp file' test "$(temps)" = 0

log_case 10
check 'log under limit: old bytes unchanged, entry appended' \
	test "$(head -n 10 "$logfile")" = "$(cat "$WORK/log.before")" -a "$(wc -l < "$logfile")" -eq 12

ln -s "$STUBS/mv-fail" "$STUBS/mv"
log_case 1500
rm -f "$STUBS/mv"
check 'log trim fails: file intact (old lines + entry)' \
	test "$(head -n 1500 "$logfile")" = "$(cat "$WORK/log.before")" -a "$(wc -l < "$logfile")" -eq 1502
check 'log trim fails: no temp file' test "$(temps)" = 0
check 'log trim fails: warning' grep -q 'Could not trim' "$WORK/out"

done_testing
