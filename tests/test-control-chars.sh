#!/usr/bin/env bash
# Text from the NordVPN API and from checkip.amazonaws.com is printed to the
# terminal: control characters in it (terminal escape sequences, C0 and C1)
# must not reach the output. nordvpn/BG-WG-16-NORDVPN and NORDVPN-SERVERS
# (country list and server table) print them as "?"; system/IP-INFO prints
# only the printable characters of the public IP answer.
. "$(dirname "$0")/lib.sh"

# Fixtures with JSON escapes (the files stay ASCII): ESC sequences, BEL and
# the C1 CSI (U+009B).
cat > "$WORK/servers.json" <<'JSON'
[{"hostname": "xa1.nordvpn.example\u001b]2;title\u0007", "station": "192.0.2.1\u009b31m", "load": 3,
  "technologies": [{"identifier": "wireguard_udp", "metadata": [{"name": "public_key", "value": "\u001b[2JAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="}]}]}]
JSON
cat > "$WORK/countries.json" <<'JSON'
[{"id": 1, "name": "Example\u001b[31mland\u009b0m", "code": "XA"}, {"id": 2, "name": null, "code": "XB"}]
JSON
stub curl 'case ${@: -1} in
	*/servers/countries) cat "$WORK/countries.json" ;;
	*/servers\?*) cat "$WORK/servers.json" ;;
	https://checkip.amazonaws.com) printf "198.51.100.1\033]2;title\007\302\2330m\n" ;;
	*) exit 6 ;;
esac'
stub tput 'exit 1'
stub ip 'printf "2: eth0    inet 192.0.2.10/24 brd 192.0.2.255 scope global eth0\n"'
export WORK

# controls FILE: how many control bytes (C0 other than tab and newline,
# DEL, UTF-8 encoded C1) FILE holds.
controls() {
	{ LC_ALL=C tr -d '\n\t' < "$1" | LC_ALL=C grep -c '[[:cntrl:]]'; } || :
	{ LC_ALL=C grep -c $'\xc2[\x80-\x9f]' "$1"; } || :
}
clean_out() { [[ "$(controls "$WORK/out" | tr '\n' ' ')" == '0 0 ' ]]; }

COLUMNS=200 "$ZSH_BIN" "$REPO/nordvpn/BG-WG-16-NORDVPN" > "$WORK/out" 2>&1
rc=$?
check "BG-WG-16-NORDVPN: exit 0 (got $rc)" test "$rc" -eq 0
check "BG-WG-16-NORDVPN: no control characters in the output (lines: $(controls "$WORK/out" | tr '\n' ' '))" clean_out
check 'BG-WG-16-NORDVPN: they are shown as "?"' grep -qF 'xa1.nordvpn.example?]2;title?' "$WORK/out"

printf '1\n' | COLUMNS=200 "$ZSH_BIN" "$REPO/nordvpn/NORDVPN-SERVERS" > "$WORK/out" 2>&1
rc=$?
check "NORDVPN-SERVERS: exit 0 (got $rc)" test "$rc" -eq 0
check "NORDVPN-SERVERS: no control characters in the country list or the table (lines: $(controls "$WORK/out" | tr '\n' ' '))" clean_out
check 'NORDVPN-SERVERS: country name shown with "?"' grep -qF 'Example?[31mland?0m' "$WORK/out"
check 'NORDVPN-SERVERS: server shown with "?"' grep -qF 'xa1.nordvpn.example?]2;title?' "$WORK/out"
check 'NORDVPN-SERVERS: a value that is not text is shown as before (null name: empty, not "null")' \
	test "$(grep -c null "$WORK/out")" = 0

for locale in C C.UTF-8; do
	LC_ALL="$locale" "$ZSH_BIN" "$REPO/system/IP-INFO" > "$WORK/out" 2>&1
	rc=$?
	check "IP-INFO ($locale): exit 0 (got $rc)" test "$rc" -eq 0
	check "IP-INFO ($locale): no control characters in the output (lines: $(controls "$WORK/out" | tr '\n' ' '))" clean_out
	check "IP-INFO ($locale): printable part of the answer shown (got: $(grep PUBLIC "$WORK/out"))" \
		grep -qx 'MY PUBLIC IP IS: 198.51.100.1]2;title0m' "$WORK/out"
done

done_testing
