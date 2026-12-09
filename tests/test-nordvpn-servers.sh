#!/usr/bin/env bash
# nordvpn/NORDVPN-SERVERS: a failed server list request is an error, not an
# empty table with exit status 0.
. "$(dirname "$0")/lib.sh"

fixtures="$(dirname "$0")/fixtures"
# curl stub: the country list from a fixture; the server list from a
# fixture or, with SERVERS_RC set, a failure like curl --fail (exit 22).
stub curl 'url="${@: -1}"
printf "%s\n" "$url" >> "$LOG/curl"
case $url in
	*/servers/countries) cat "$FIXTURES/nordvpn-countries.json" ;;
	*/servers\?*) [[ -n "$SERVERS_RC" ]] && exit "$SERVERS_RC"; cat "$FIXTURES/nordvpn-servers.json" ;;
	*) exit 6 ;;
esac'

mkdir -p "$WORK/log"
# run_servers SERVERS_RC [ANSWER]: ANSWER (default 1) is typed at the prompt.
run_servers() {
	rm -f "$WORK/log/curl"
	printf '%s\n' "${2-1}" | LOG="$WORK/log" FIXTURES="$fixtures" SERVERS_RC="$1" "$ZSH_BIN" "$REPO/nordvpn/NORDVPN-SERVERS" > "$WORK/out" 2>&1
}

run_servers ''
check 'server list: exit 0' test $? -eq 0
check 'server list: least loaded server listed' grep -q 'xa7.nordvpn.example' "$WORK/out"

run_servers 22
check 'server list request fails: exit 1' test $? -eq 1

# Anything but a numeric id is a usage error (exit 2) and is never put
# into the API request.
for answer in 'abc' '1&limit=5000' ''; do
	run_servers '' "$answer"
	rc=$?
	check "answer \"$answer\": exit 2 (got $rc)" test "$rc" -eq 2
	check "answer \"$answer\": no server list request" test "$(grep -c '/servers?' "$WORK/log/curl")" -eq 0
done

done_testing
