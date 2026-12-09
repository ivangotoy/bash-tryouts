#!/usr/bin/env bash
# system/odroid-cpu-temp.sh (on a copy whose thermal zone paths point to
# scratch): both temperatures in degrees; a zone that cannot be read ends
# the run with exit 1 instead of printing an empty value.
. "$(dirname "$0")/lib.sh"

zones="$WORK/thermal"
script="$(patched system/odroid-cpu-temp.sh "s|/sys/class/thermal/|$zones/|g")" || exit 1
mkdir -p "$zones/thermal_zone0" "$zones/thermal_zone1"
printf '45500\n' > "$zones/thermal_zone0/temp"
printf '51000\n' > "$zones/thermal_zone1/temp"

"$BASH_BIN" "$script" > "$WORK/out" 2>&1
rc=$?
check "exit 0 (got $rc)" test "$rc" -eq 0
check "both zones in degrees (got: $(tr '\n' ' ' < "$WORK/out"))" \
	test "$(cat "$WORK/out")" = "$(printf 'TEMP0 IS: 45.5C\nTEMP1 IS: 51C')"

rm -f "$zones/thermal_zone1/temp"
"$BASH_BIN" "$script" > "$WORK/out" 2>&1
rc=$?
check "zone missing: exit 1 (got $rc)" test "$rc" -eq 1
check 'zone missing: no temperature line printed' test "$(grep -c 'TEMP' "$WORK/out")" -eq 0

done_testing
