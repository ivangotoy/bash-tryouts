#!/usr/bin/env bash
# restic-backup/BACKUP-SCRIPT: restic check runs after forget/prune (a
# damaged repository fails the run); a failed restic step shows restic's
# error message; a Google Drive mount that does not go away
# after the backup is reported as a failure, not as "UNMOUNTED"; an
# interrupted run (INT/TERM) still unlocks and unmounts, exit 130/143; a
# password file readable by group/other gets a warning, the backup still runs;
# a missing include or exclude list file is named before the drive is mounted.
. "$(dirname "$0")/lib.sh"

home="$WORK/home"
mkdir -p "$home/GoogleDriveBackup/restic-repo" "$WORK/log"
: > "$home/GoogleDriveBackup/restic-repo/config"
printf '%s\n' "$home/Documents" > "$home/restic-includes.conf"
: > "$home/restic-excludes.conf"

stub google-drive-ocamlfuse 'printf "%s\n" "$*" >> "$LOG/gdrive"; : > "$LOG/mounted"'
# restic stub; SIGNAL=INT|TERM: "backup" sends it to the script, like a
# Ctrl-C or a kill during the backup; BACKUP_RC: exit status of "backup"
# (3: snapshot made, some files could not be read); UNLOCK_FAIL: "unlock"
# fails the way restic does with a wrong password (message on stderr,
# exit 12); CHECK_RC: exit status of "check" (1: the repository has
# errors, message on stderr). Like restic, "backup" fails (exit 1)
# when its --files-from or --exclude-file file does not exist.
stub restic 'printf "%s\n" "$*" >> "$LOG/restic"
[[ -n "$UNLOCK_FAIL" && " $* " == *" unlock "* ]] && { printf "Fatal: wrong password or no key found\n" >&2; exit 12; }
for a; do
	case $a in --files-from=*|--exclude-file=*) [[ -f "${a#*=}" ]] || exit 1 ;; esac
done
[[ -n "$SIGNAL" && " $* " == *" backup "* ]] && kill -s "$SIGNAL" "$PPID"
[[ " $* " == *" backup "* ]] && exit "${BACKUP_RC:-0}"
if [[ " $* " == *" check "* && -n "$CHECK_RC" ]]; then printf "Fatal: repository contains errors\n" >&2; exit "$CHECK_RC"; fi
exit 0'
stub fusermount3 'printf "%s\n" "$*" >> "$LOG/fusermount3"; [[ -z "$STUCK" ]] && rm -f "$LOG/mounted"; exit 0'
# mount stub: lists the drive while "$LOG/mounted" exists.
stub mount '[[ -e "$LOG/mounted" ]] && printf "gdfuse on %s type fuse.gdfuse (rw)\n" "$HOME/GoogleDriveBackup"; exit 0'

run_backup() {
	: > "$WORK/log/mounted"
	rm -f "$WORK/log/restic" "$WORK/log/gdrive"
	HOME="$home" LOG="$WORK/log" STUCK="$1" SIGNAL="$2" "$ZSH_BIN" "$REPO/restic-backup/BACKUP-SCRIPT" > "$WORK/out" 2> "$WORK/err"
}

run_backup ''
rc=$?
check "backup: exit 0 (got $rc)" test "$rc" -eq 0
check 'backup: restic backup ran' grep -q '^--cleanup-cache --compression max -q backup' "$WORK/log/restic"
check 'backup: drive unmounted' test ! -e "$WORK/log/mounted"

run_backup 1
rc=$?
check "drive stays mounted: exit 1 (got $rc)" test "$rc" -eq 1
check 'drive stays mounted: not reported as unmounted' test "$(grep -c 'DIR UNMOUNTED' "$WORK/out")" -eq 0

# restic exit 3 (some files unreadable, snapshot made): reported, not a
# failure; old snapshots still pruned.
BACKUP_RC=3 run_backup ''
rc=$?
check "backup incomplete (restic 3): exit 0 (got $rc)" test "$rc" -eq 0
check 'backup incomplete (restic 3): reported' grep -q 'BACKUP INCOMPLETE' "$WORK/out"
check 'backup incomplete (restic 3): forget/prune still ran' grep -q ' forget ' "$WORK/log/restic"

# restic check runs after forget/prune by default; a damaged repository
# fails the run (unmounted, not reported as ended); check=0 skips it.
run_backup ''
check 'backup: restic check ran after forget/prune' \
	test "$(grep -oE -- '-q (forget|check)' "$WORK/log/restic" | cut -d ' ' -f 2 | tr '\n' ' ')" = 'forget check '
CHECK_RC=1 run_backup ''
rc=$?
check "restic check fails: exit 1 (got $rc)" test "$rc" -eq 1
check 'restic check fails: reported as CHECK FAILED' grep -q 'CHECK FAILED' "$WORK/out"
check "restic check fails: restic's message shown" grep -q '^Fatal: repository contains errors' "$WORK/err"
check 'restic check fails: drive unmounted, not reported as ended' \
	bash -c '[[ ! -e "$1/mounted" ]] && ! grep -q "BACKUP ENDED" "$2"' _ "$WORK/log" "$WORK/out"
nocheck="$(patched restic-backup/BACKUP-SCRIPT 's/^check=1$/check=0/')" || exit 1
: > "$WORK/log/mounted"
rm -f "$WORK/log/restic"
HOME="$home" LOG="$WORK/log" "$ZSH_BIN" "$nocheck" > "$WORK/out" 2> "$WORK/err"
rc=$?
check "check=0: exit 0 (got $rc)" test "$rc" -eq 0
check 'check=0: no restic check' test "$(grep -c ' check' "$WORK/log/restic")" -eq 0

# A failing restic step shows restic's own error message, not only FAILED.
UNLOCK_FAIL=1 run_backup ''
rc=$?
check "restic unlock fails: exit 1 (got $rc)" test "$rc" -eq 1
check 'restic unlock fails: reported as failed' grep -q 'UNLOCK FAILED' "$WORK/out"
check "restic unlock fails: restic's message shown (stderr: $(head -c 200 "$WORK/err"))" \
	grep -q '^Fatal: wrong password or no key found' "$WORK/err"
check 'restic unlock fails: drive unmounted' test ! -e "$WORK/log/mounted"

for sig in INT:130 TERM:143; do
	run_backup '' "${sig%%:*}"
	rc=$?
	check "SIG${sig%%:*} during backup: exit ${sig#*:} (got $rc)" test "$rc" -eq "${sig#*:}"
	check "SIG${sig%%:*} during backup: drive unmounted" test ! -e "$WORK/log/mounted"
	check "SIG${sig%%:*} during backup: repo unlocked after the backup" \
		test "$(sed -n '/ backup /,$p' "$WORK/log/restic" | grep -c ' unlock$')" -ge 1
	check "SIG${sig%%:*} during backup: no forget/prune, not reported as ended" \
		test "$(grep -c forget "$WORK/log/restic")$(grep -c 'BACKUP ENDED' "$WORK/out")" = 00
done

printf 'example-password\n' > "$home/.restic-password"
for mode in 600:0 400:0 640:1 604:1 644:1; do
	chmod "${mode%%:*}" "$home/.restic-password"
	run_backup ''
	rc=$?
	check "password file mode ${mode%%:*}: backup runs, exit 0 (got $rc)" test "$rc" -eq 0
	check "password file mode ${mode%%:*}: warnings on stderr = ${mode#*:}" \
		test "$(grep -c 'restic-password is readable by group or others' "$WORK/err")" = "${mode#*:}"
done
chmod 600 "$home/.restic-password"

for list in restic-includes.conf restic-excludes.conf; do
	mv "$home/$list" "$WORK/$list"
	run_backup ''
	rc=$?
	mv "$WORK/$list" "$home/$list"
	check "$list missing: exit 1 (got $rc)" test "$rc" -eq 1
	check "$list missing: named in the output" grep -q "List file $home/$list not found" "$WORK/out"
	check "$list missing: drive not mounted, no backup" \
		bash -c '[[ ! -e "$1/gdrive" ]] && ! grep -qs " backup " "$1/restic"' _ "$WORK/log"
done

done_testing
