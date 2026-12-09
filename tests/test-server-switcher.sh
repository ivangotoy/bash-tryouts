#!/usr/bin/env bash
# nordvpn/SERVER-SWITCHER (root only: run as root of a user namespace, on a
# copy whose config path points to a fixture).
. "$(dirname "$0")/lib.sh"
need_userns

conf="$WORK/bg.conf"
script="$(patched nordvpn/SERVER-SWITCHER "s|^file=\"/etc/wireguard/bg.conf\"|file=\"$conf\"|")" || exit 1
mkdir -p "$WORK/log"
stub systemctl 'printf "%s\n" "$*" >> "$LOG/systemctl"'
stub tput 'exit 1'

# run_switcher [CONF]: run on a copy of CONF (default: the repo's bg.conf).
run_switcher() {
	cp "${1:-$REPO/nordvpn/bg.conf}" "$conf"
	LOG="$WORK/log" "$TIMEOUT_BIN" 10 "$UNSHARE_BIN" -r "$ZSH_BIN" "$script" > "$WORK/out" 2>&1
}

# API that never answers: with --max-time curl gives up (exit 28).
stub curl 'for a; do [[ "$a" == --max-time ]] && exit 28; done
exec "'"$SLEEP_BIN"'" 20'
run_switcher
rc=$?
check "API timeout: exit 1 (got $rc)" test "$rc" -eq 1
check 'API timeout: config unchanged' cmp -s "$REPO/nordvpn/bg.conf" "$conf"

# API answer from a fixture: bg7 is the least loaded server. The public IP
# is answered only over https with TLS 1.3 (--tlsv1.3); CHECKIP: the answer
# (printf %b escapes).
stub curl 'case ${@: -1} in
	*/v1/servers\?*) cat "${SERVERS_JSON:-$FIXTURES/nordvpn-servers-bg.json}" ;;
	https://checkip.amazonaws.com) [[ " $* " == *" --tlsv1.3 "* ]] || exit 35; printf "%b\n" "${CHECKIP:-198.51.100.1}" ;;
	*) exit 6 ;;
esac'
FIXTURES="$(dirname "$0")/fixtures"
export FIXTURES

rm -f "$WORK/log/systemctl"
run_switcher
rc=$?
check "switch: exit 0 (got $rc)" test "$rc" -eq 0
check 'switch: Endpoint is bg7' grep -qx 'Endpoint = bg7.nordvpn.com:51820' "$conf"
check 'switch: PublicKey of bg7' grep -qx 'PublicKey = BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=' "$conf"
check 'switch: wg-quick@bg restarted' grep -qx 'restart wg-quick@bg' "$WORK/log/systemctl"
check 'switch: current IP shown (https)' grep -qx 'CURRENT IP IS: 198.51.100.1' "$WORK/out"
check 'switch: new IP shown (https)' grep -qx 'NEW IP IS: 198.51.100.1' "$WORK/out"

# The config already names the least loaded server with its key: no edit,
# no restart.
cp "$conf" "$WORK/bg7.conf"
rm -f "$WORK/log/systemctl"
run_switcher "$WORK/bg7.conf"
rc=$?
check "already the best: exit 0 (got $rc)" test "$rc" -eq 0
check 'already the best: config unchanged' cmp -s "$WORK/bg7.conf" "$conf"
check 'already the best: no restart' test ! -e "$WORK/log/systemctl"

# The API answers a public key that is not a WireGuard key: no edit, no
# restart, exit 1.
sed 's|BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=|not-a-key|' "$FIXTURES/nordvpn-servers-bg.json" > "$WORK/servers-badkey.json"
rm -f "$WORK/log/systemctl"
SERVERS_JSON="$WORK/servers-badkey.json" run_switcher
rc=$?
check "invalid public key: exit 1 (got $rc)" test "$rc" -eq 1
check 'invalid public key: config unchanged' cmp -s "$REPO/nordvpn/bg.conf" "$conf"
check 'invalid public key: no restart' test ! -e "$WORK/log/systemctl"

# Control characters in the public IP answer (terminal escape sequences)
# are not printed.
CHECKIP='198.51.100.1\033]2;title\007\0302\02330m' run_switcher
rc=$?
check "control characters in the IP answer: exit 0 (got $rc)" test "$rc" -eq 0
check "control characters in the IP answer: only the printable part shown (got: $(grep -a 'IP IS' "$WORK/out" | LC_ALL=C tr -c '[:print:]\n' '#' | tr '\n' ' '))" \
	test "$(grep -ac '^\(CURRENT\|NEW\) IP IS: 198.51.100.1\]2;title0m$' "$WORK/out")" = 2

# The config cannot be edited (e.g. read-only /etc): no restart, exit 1.
stub sed 'exit 4'
rm -f "$WORK/log/systemctl"
run_switcher
rc=$?
rm -f "$STUBS/sed"
check "config edit fails: exit 1 (got $rc)" test "$rc" -eq 1
check 'config edit fails: no restart' test ! -e "$WORK/log/systemctl"

done_testing
