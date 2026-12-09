#!/usr/bin/env bash
# cron/blacklist.sh -n / --dry-run (on a copy whose access.log path points
# to a fixture): prints the addresses it would ban, one per line, IPv4
# first; needs no root and touches nothing (no ipset, no iptables, no
# ~/blacklist). Any other argument is a usage error. Runs as the calling
# user, so it needs no user namespace.
. "$(dirname "$0")/lib.sh"

fixtures="$(cd "$(dirname "$0")/fixtures" && pwd)"
script="$(patched cron/blacklist.sh "s|^log=\"/var/log/nginx/access.log\"|log=\"$fixtures/nginx-access.txt\"|")" || exit 1
home="$WORK/home"
mkdir -p "$home" "$WORK/log"
for cmd in ipset iptables ip6tables iptables-save ip6tables-save; do
	stub "$cmd" 'printf "%s %s\n" "$(basename "$0")" "$*" >> "$LOG/calls"'
done

run_dry() {
	rm -f "$WORK/log/calls"
	HOME="$home" LOG="$WORK/log" "$ZSH_BIN" "$script" "$@" > "$WORK/out" 2> "$WORK/err"
}
untouched() { [[ ! -e "$WORK/log/calls" && ! -e "$home/blacklist" ]]; }

for flag in -n --dry-run; do
	run_dry "$flag"
	rc=$?
	check "$flag as non-root: exit 0 (got $rc, stderr: $(head -c 200 "$WORK/err"))" test "$rc" -eq 0
	check "$flag: the addresses it would ban (got: $(tr '\n' ' ' < "$WORK/out"))" \
		test "$(cat "$WORK/out")" = "$(printf '203.0.113.5\n2001:db8::5')"
	check "$flag: no ipset/iptables call, no ~/blacklist" untouched
done

run_dry --bogus
rc=$?
check "unknown argument: exit 2 (got $rc)" test "$rc" -eq 2
check 'unknown argument: usage on stderr' grep -q '^Usage: .*\[-n|--dry-run\]' "$WORK/err"
check 'unknown argument: nothing touched' untouched

# A log with nothing to ban: no output at all, exit 0 (last: the copy
# replaces the one $script points to).
printf '198.51.100.9 - - [14/Nov/2026:10:00:02 +0000] "GET /index.html HTTP/1.1" 200 512 "-" "-"\n' > "$WORK/clean.log"
clean="$(patched cron/blacklist.sh "s|^log=\"/var/log/nginx/access.log\"|log=\"$WORK/clean.log\"|")" || exit 1
mv "$clean" "$WORK/blacklist-clean.sh"
HOME="$home" LOG="$WORK/log" "$ZSH_BIN" "$WORK/blacklist-clean.sh" -n > "$WORK/out" 2> "$WORK/err"
rc=$?
check "nothing to ban: exit 0 (got $rc)" test "$rc" -eq 0
check "nothing to ban: no output (got $(wc -c < "$WORK/out") bytes)" test ! -s "$WORK/out"

done_testing
