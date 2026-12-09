#!/usr/bin/env bash
# system/bulk-apk-installer.sh: every *.apk and *.APK file in the current
# directory tree is installed, by its path, also with a space in the name;
# a failed install makes the run fail and is counted; no adb or no apk
# file is a clear error.
. "$(dirname "$0")/lib.sh"

mkdir -p "$WORK/log"
# adb stub: one line per install; a file whose name has "fail" in it is
# refused like adb does (exit 1).
stub adb 'printf "%s\n" "$*" >> "$LOG/adb"; [[ "$2" != *fail* ]]'

apks="$WORK/apks"
mkdir -p "$apks/sub" "$apks/dir.apk"
: > "$apks/a.apk"
: > "$apks/B.APK"
: > "$apks/c d.apk"
: > "$apks/sub/e.apk"
: > "$apks/notes.txt"

run_installer() {
	rm -f "$WORK/log/adb"
	(cd "$1" && LOG="$WORK/log" "$ZSH_BIN" "$REPO/system/bulk-apk-installer.sh") > "$WORK/out" 2>&1
}
installed() { LC_ALL=C sort "$WORK/log/adb" 2>/dev/null | tr '\n' '|'; }

run_installer "$apks"
rc=$?
check "four apk files: exit 0 (got $rc)" test "$rc" -eq 0
check "four apk files: each installed once by its path (got: $(installed))" \
	test "$(installed)" = 'install ./B.APK|install ./a.apk|install ./c d.apk|install ./sub/e.apk|'

: > "$apks/sub/fail.apk"
run_installer "$apks"
rc=$?
rm -f "$apks/sub/fail.apk"
check "one install fails: exit 1 (got $rc)" test "$rc" -eq 1
check 'one install fails: the others still installed' test "$(grep -c '^install ' "$WORK/log/adb")" -eq 5
check 'one install fails: counted' grep -q '^1 of 5 apk files failed to install' "$WORK/out"

mkdir -p "$WORK/empty"
run_installer "$WORK/empty"
rc=$?
check "no apk file: exit 1 (got $rc)" test "$rc" -eq 1
check 'no apk file: says so' grep -q '^No apk files found' "$WORK/out"

rm -f "$STUBS/adb"
run_installer "$apks"
rc=$?
check "no adb: exit 1 (got $rc)" test "$rc" -eq 1
check 'no adb: says so' grep -q '^No ADB' "$WORK/out"

done_testing
