#!/usr/bin/env bash
# system/stats.sh: memory, / and /boot usage and the load average, with
# sizes taken in fixed units (df -BG / -BM), so a multi-terabyte disk is not
# printed as "1/1GB"; /boot is left out when it is not a mount point.
. "$(dirname "$0")/lib.sh"

stub free 'printf "               total        used        free      shared  buff/cache   available\n"
printf "Mem:            8000        2000        4000         100        2000        5900\n"
printf "Swap:           2048           0        2048\n"'
# df stub like GNU df: -BG / -BM give whole units with a suffix, -h gives
# rounded human sizes (1.8T); NOBOOT: /boot is not a mount point (df
# reports the file system of / for it). /boot is answered in MB whatever
# the unit (the script asks for -BM).
stub df 'unit="$1" path="$2"
printf "Filesystem     Size Used Avail Use%% Mounted on\n"
if [[ "$path" == /boot && -z "$NOBOOT" ]]; then
	printf "/dev/example1  1022M 300M 723M 30%% /boot\n"
	exit 0
fi
case $unit in
	-BG) printf "/dev/example2  1831G 1170G 568G 68%% /\n" ;;
	-BM) printf "/dev/example2  1875000M 1198000M 581000M 68%% /\n" ;;
	*) printf "/dev/example2  1.8T 1.2T 568G 68%% /\n" ;;
esac'

run_stats() {
	env "$@" "$ZSH_BIN" "$REPO/system/stats.sh" > "$WORK/out" 2>&1
}

run_stats
rc=$?
check "exit 0 (got $rc)" test "$rc" -eq 0
check 'memory line' grep -qx 'Memory Usage: 2000/8000MB (25.00%)' "$WORK/out"
check "/ in whole GB (got: $(grep 'of / ' "$WORK/out"))" \
	grep -qx 'Disk Usage of / e.g. /dev/sda2 is: 1170/1831GB (68%) FREE SPACE: 568GB' "$WORK/out"
check '/boot in MB' grep -qx 'Disk Usage of /boot e.g. /dev/sda1 is: 300/1022MB (30%) FREE SPACE: 723MB' "$WORK/out"
check 'load average with two decimals' grep -qE '^CPU Load: [0-9]+\.[0-9]{2}$' "$WORK/out"

run_stats NOBOOT=1
rc=$?
check "/boot not a mount point: exit 0 (got $rc)" test "$rc" -eq 0
check '/boot not a mount point: no /boot line' test "$(grep -c '/boot' "$WORK/out")" -eq 0

done_testing
