#!/usr/bin/env bash
# nordvpn/BG-WG-16-NORDVPN asks for Bulgaria (33) or the numeric country
# id given as its argument; ES-WG-16-NORDVPN runs it with Spain (202).
# Anything but one numeric argument is a usage error with no API request.
. "$(dirname "$0")/lib.sh"

fixtures="$(cd "$(dirname "$0")/fixtures" && pwd)"
mkdir -p "$WORK/log"
stub curl 'printf "%s\n" "${@: -1}" >> "$LOG/curl"
case ${@: -1} in
	*/servers\?*) cat "$FIXTURES/nordvpn-servers.json" ;;
	*) exit 6 ;;
esac'
stub tput 'exit 1'

# run_wg16 SCRIPT ARG...: output in $WORK/out, requested URLs in $LOG/curl.
run_wg16() {
	local script="$1"
	shift
	rm -f "$WORK/log/curl"
	LOG="$WORK/log" FIXTURES="$fixtures" "$ZSH_BIN" "$REPO/nordvpn/$script" "$@" > "$WORK/out" 2>&1
}
asked() { grep -oE 'country_id\\\]=[0-9]+' "$WORK/log/curl" 2>/dev/null | cut -d = -f 2 | tr '\n' ' '; }

run_wg16 BG-WG-16-NORDVPN
rc=$?
check "BG, no argument: exit 0 (got $rc)" test "$rc" -eq 0
check "BG, no argument: asks for country 33 (got: $(asked))" test "$(asked)" = '33 '

run_wg16 BG-WG-16-NORDVPN 202
rc=$?
check "BG 202: exit 0 (got $rc)" test "$rc" -eq 0
check "BG 202: asks for country 202 (got: $(asked))" test "$(asked)" = '202 '
cp "$WORK/out" "$WORK/out.bg202"

run_wg16 ES-WG-16-NORDVPN
rc=$?
check "ES: exit 0 (got $rc)" test "$rc" -eq 0
check "ES: asks for country 202 (got: $(asked))" test "$(asked)" = '202 '
check 'ES: same output as BG 202' cmp -s "$WORK/out" "$WORK/out.bg202"

for args in abc '1&limit=5000' '1 2'; do
	# shellcheck disable=SC2086  # '1 2' is two arguments on purpose
	run_wg16 BG-WG-16-NORDVPN $args
	rc=$?
	check "BG \"$args\": exit 2 (got $rc)" test "$rc" -eq 2
	check "BG \"$args\": usage shown, no API request" \
		bash -c 'grep -q "^Usage: " "$1" && [[ ! -e "$2" ]]' _ "$WORK/out" "$WORK/log/curl"
done

done_testing
