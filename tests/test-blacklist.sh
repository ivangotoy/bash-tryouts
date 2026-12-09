#!/usr/bin/env bash
# cron/blacklist.sh (root only: run as root of a user namespace, on a copy
# whose access.log path points to a fixture). The ban lists are only
# replaced when the new list was built and saved, by loading it into
# temporary sets and swapping those in (the live sets are never flushed);
# any failure leaves the live sets alone, logs FAILED and exits 1.
. "$(dirname "$0")/lib.sh"
need_userns

fixtures="$(cd "$(dirname "$0")/fixtures" && pwd)"
script="$(patched cron/blacklist.sh "s|^log=\"/var/log/nginx/access.log\"|log=\"$fixtures/nginx-access.txt\"|")" || exit 1
home="$WORK/home"
state="$home/blacklist"
mkdir -p "$home" "$WORK/log"

# ipset stub: logs every call; keeps what restore reads; NOSETS: the live
# sets do not exist yet; RESTORE_RC / SWAP6_RC: make restore or the IPv6
# swap fail. restore reads at most 100 kB (stdin may be /dev/full).
stub ipset 'printf "%s\n" "$*" >> "$LOG/ipset"
case " $* " in
	*" restore "*) head -c 100000 > "$LOG/restore.in"; exit "${RESTORE_RC:-0}" ;;
	*" swap blacklist6-new blacklist6 "*) exit "${SWAP6_RC:-0}" ;;
	*" list "*) [[ -z "$NOSETS" ]]; exit ;;
esac
exit 0'
# iptables-save stubs: the DROP rule is there; RULES=none: it is missing;
# RULES=big: it is followed by ~1.8 MB of other rules (a large ruleset);
# RULES=fail4 / fail6: iptables-save / ip6tables-save fails, prints nothing.
stub iptables-save '[[ "$RULES" == none ]] && exit 0
[[ "$RULES" == fail4 ]] && exit 1
printf -- "-A INPUT -m set --match-set blacklist src -j DROP\n"
if [[ "$RULES" == big ]]; then
	for ((i = 0; i < 30000; i++)); do printf -- "-A EXAMPLE -s 198.51.100.%d/32 -j RETURN -m comment --comment padding\n" $((i % 250)); done
fi'
stub ip6tables-save '[[ "$RULES" == none ]] && exit 0
[[ "$RULES" == fail6 ]] && exit 1
printf -- "-A INPUT -m set --match-set blacklist6 src -j DROP\n"
if [[ "$RULES" == big ]]; then
	for ((i = 0; i < 30000; i++)); do printf -- "-A EXAMPLE -s 2001:db8::%x/128 -j RETURN -m comment --comment padding\n" $((i % 250)); done
fi'
stub iptables 'printf "%s\n" "$*" >> "$LOG/iptables"'
stub ip6tables 'printf "%s\n" "$*" >> "$LOG/iptables"'

run_blacklist() {
	rm -f "$WORK/log/ipset" "$WORK/log/restore.in" "$WORK/log/iptables"
	HOME="$home" LOG="$WORK/log" "$@" "$UNSHARE_BIN" -r "$ZSH_BIN" "$script" > "$WORK/out" 2>&1
}

# ipset_log ERE: how many ipset calls match (0 when ipset was never called).
ipset_log() { [[ -e "$WORK/log/ipset" ]] || { printf '0\n'; return; }; grep -cE "$1" "$WORK/log/ipset"; }
# The live sets are emptied or removed by flush/destroy, or filled by a
# restore that names them.
live_untouched() {
	[[ "$(ipset_log '(^| )(flush|destroy) blacklist6?$')" == 0 ]] &&
		! grep -qE '^(create|add) blacklist6? ' "$WORK/log/restore.in" 2>/dev/null
}
last_status() { tail -n 1 "$state/status"; }

run_blacklist env
rc=$?
check "rebuild: exit 0 (got $rc)" test "$rc" -eq 0
check 'rebuild: probing IPv4 client banned' grep -qx 'add blacklist 203.0.113.5' "$state/ipsets.conf"
check 'rebuild: probing IPv6 client banned' grep -qx 'add blacklist6 2001:db8::5' "$state/ipsets.conf"
check 'rebuild: whitelisted, clean and User-Agent-only clients not banned' \
	test "$(grep -c '^add ' "$state/ipsets.conf")" -eq 2
check 'rebuild: temporary sets get ipsets.conf with only the set names changed' \
	test "$(sed -E 's/^(create|add) (blacklist6?) /\1 \2-new /' "$state/ipsets.conf")" = "$(cat "$WORK/log/restore.in")"
check 'rebuild: live sets never flushed or destroyed' live_untouched
check 'rebuild: IPv4 set swapped in' test "$(ipset_log 'swap blacklist-new blacklist$')" = 1
check 'rebuild: IPv6 set swapped in' test "$(ipset_log 'swap blacklist6-new blacklist6$')" = 1
check 'rebuild: temporary sets destroyed' test "$(ipset_log 'destroy blacklist6?-new$')" -ge 2
check 'rebuild: status OK' grep -q '^Cron blacklisting status OK' <(last_status)
check 'rebuild: DROP rules present, none added' test ! -e "$WORK/log/iptables"

# The DROP rules are added only when they are missing, also when the
# ruleset is large (the check must read all of it, not stop the reader).
run_blacklist env RULES=big
rc=$?
check "large ruleset: exit 0 (got $rc)" test "$rc" -eq 0
check "large ruleset: no DROP rule added again (got: $(cat "$WORK/log/iptables" 2>/dev/null))" test ! -e "$WORK/log/iptables"
run_blacklist env RULES=none
rc=$?
check "DROP rules missing: exit 0 (got $rc)" test "$rc" -eq 0
check 'DROP rules missing: one IPv4 and one IPv6 rule added' \
	test "$(grep -cxE -- '-I INPUT -m set --match-set blacklist6? src -j DROP' "$WORK/log/iptables" 2>/dev/null)" = 2

# A failed iptables-save is not an empty ruleset: no DROP rule is added
# (it would be added again on every run); the ban lists are still rebuilt.
for fail in fail4:iptables-save fail6:ip6tables-save; do
	save="${fail#*:}" fail="${fail%%:*}"
	run_blacklist env RULES="$fail"
	rc=$?
	check "$fail: exit 1 (got $rc)" test "$rc" -eq 1
	check "$fail: no DROP rule added (got: $(cat "$WORK/log/iptables" 2>/dev/null))" test ! -e "$WORK/log/iptables"
	check "$fail: both sets swapped in" test "$(ipset_log 'swap blacklist6?-new blacklist6?$')" = 2
	check "$fail: named on stderr" grep -q "^$save failed" "$WORK/out"
done

run_blacklist env NOSETS=1
rc=$?
check "first run: exit 0 (got $rc)" test "$rc" -eq 0
check 'first run: live sets created' test "$(ipset_log '^create blacklist6? hash:ip')" = 2
check 'first run: swapped in' test "$(ipset_log 'swap blacklist6?-new blacklist6?$')" = 2

run_blacklist env RESTORE_RC=1
rc=$?
check "ipset restore fails: exit 1 (got $rc)" test "$rc" -eq 1
check 'ipset restore fails: nothing swapped' test "$(ipset_log ' swap ')" = 0
check 'ipset restore fails: live sets untouched' live_untouched
check 'ipset restore fails: temporary sets destroyed' test "$(ipset_log 'destroy blacklist6?-new$')" -ge 2
check 'ipset restore fails: FAILED status line' grep -q 'status FAILED' <(last_status)

run_blacklist env SWAP6_RC=1
rc=$?
check "IPv6 swap fails: exit 1 (got $rc)" test "$rc" -eq 1
check 'IPv6 swap fails: IPv4 set swapped back' test "$(ipset_log 'swap blacklist-new blacklist$')" = 2
check 'IPv6 swap fails: live sets untouched' live_untouched
check 'IPv6 swap fails: FAILED status line' grep -q 'status FAILED' <(last_status)

# awk cannot read the log: the sets are not touched.
stub awk 'exit 2'
run_blacklist env
rc=$?
rm -f "$STUBS/awk"
check "log not parsed: exit 1 (got $rc)" test "$rc" -eq 1
check 'log not parsed: no restore or swap' test "$(ipset_log ' (restore|swap|flush) ')" = 0

# ipsets.conf cannot be written (full disk): the sets are not touched.
rm -f "$state/ipsets.conf"
ln -s /dev/full "$state/ipsets.conf"
run_blacklist env
rc=$?
rm -f "$state/ipsets.conf"
check "ipsets.conf not written: exit 1 (got $rc)" test "$rc" -eq 1
check 'ipsets.conf not written: no restore or swap' test "$(ipset_log ' (restore|swap|flush) ')" = 0

# Ban patterns: dots in file names are literal, "/(w|x)?shell" is a group.
# Every request is a 404, so only the pattern decides.
plog="$WORK/patterns.txt"
for req in 192.0.2.21:/systemXphp 192.0.2.22:/system.php 192.0.2.23:/wshell \
	192.0.2.24:/shell 192.0.2.25:/xshell 192.0.2.26:/wp-loginXphp 192.0.2.27:/wp-login.php \
	'192.0.2.28:/(shell' '192.0.2.29:/|shell' 192.0.2.30:/mainXinstallerXphp \
	192.0.2.31:/TelerikXWebXUI 192.0.2.32:/Telerik.Web.UI; do
	printf '%s - - [14/Nov/2026:10:00:00 +0000] "GET %s HTTP/1.1" 404 153 "-" "Mozilla/5.0"\n' "${req%%:*}" "${req#*:}"
done > "$plog"
pscript="$(patched cron/blacklist.sh "s|^log=\"/var/log/nginx/access.log\"|log=\"$plog\"|")" || exit 1
mv "$pscript" "$WORK/blacklist-patterns.sh"
HOME="$home" LOG="$WORK/log" "$UNSHARE_BIN" -r "$ZSH_BIN" "$WORK/blacklist-patterns.sh" > "$WORK/out" 2>&1
banned="$(sed -n 's/^add blacklist //p' "$state/ipsets.conf" | tr '\n' ' ')"
check "patterns: banned set (got: $banned)" \
	test "$banned" = '192.0.2.22 192.0.2.23 192.0.2.24 192.0.2.25 192.0.2.27 192.0.2.32 '

# Only IP addresses reach ipset: a first field that is a network, a range
# or not an address at all is skipped (every request below earns a ban).
flog="$WORK/field1.txt"
for client in 198.51.100.0/24 192.0.2.1-192.0.2.200 unix: example.org 192.0.2.40 '::ffff:192.0.2.41' 2001:DB8::A; do
	printf '%s - - [14/Nov/2026:10:00:00 +0000] "GET /wp-login.php HTTP/1.1" 404 153 "-" "-"\n' "$client"
done > "$flog"
fscript="$(patched cron/blacklist.sh "s|^log=\"/var/log/nginx/access.log\"|log=\"$flog\"|")" || exit 1
mv "$fscript" "$WORK/blacklist-field1.sh"
HOME="$home" LOG="$WORK/log" "$UNSHARE_BIN" -r "$ZSH_BIN" "$WORK/blacklist-field1.sh" > "$WORK/out" 2>&1
added="$(grep '^add ' "$state/ipsets.conf" | tr '\n' ' ')"
check "client field: only addresses added (got: $added)" \
	test "$added" = 'add blacklist 192.0.2.40 add blacklist6 2001:DB8::A add blacklist6 ::ffff:192.0.2.41 '

# ~/blacklist/status keeps its newest 1000 lines (trimmed after the write,
# via a temp file and mv; a failed trim leaves the file and no temp file).
stub mv-fail 'exit 1'
# (the patterns case above moved the shared copy away: make it again)
script="$(patched cron/blacklist.sh "s|^log=\"/var/log/nginx/access.log\"|log=\"$fixtures/nginx-access.txt\"|")" || exit 1
status_case() {
	rm -f "$state/status"
	for ((i = 1; i <= $1; i++)); do printf 'Cron blacklisting status OK - run %d\n' "$i"; done > "$state/status"
	cp "$state/status" "$WORK/status.before"
	run_blacklist env
}
status_case 1200
check 'status over limit: exactly 1000 lines' test "$(wc -l < "$state/status")" -eq 1000
check 'status over limit: newest 999 old lines kept' \
	test "$(head -n 999 "$state/status")" = "$(tail -n 999 "$WORK/status.before")"
check 'status over limit: the line just written is last' grep -q '^Cron blacklisting status OK - [A-Z]' <(tail -n 1 "$state/status")
check 'status over limit: no temp file' test "$(count_existing "$state"/status.*)" = 0

status_case 10
check 'status under limit: old bytes unchanged, one line added' \
	test "$(head -n 10 "$state/status")" = "$(cat "$WORK/status.before")" -a "$(wc -l < "$state/status")" -eq 11

ln -s "$STUBS/mv-fail" "$STUBS/mv"
status_case 1200
rm -f "$STUBS/mv"
check 'status trim fails: file intact (old lines + new line)' \
	test "$(head -n 1200 "$state/status")" = "$(cat "$WORK/status.before")" -a "$(wc -l < "$state/status")" -eq 1201
check 'status trim fails: no temp file' test "$(count_existing "$state"/status.*)" = 0
check 'status trim fails: warning' grep -q 'Could not trim' "$WORK/out"

done_testing
