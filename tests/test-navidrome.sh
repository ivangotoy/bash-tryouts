#!/usr/bin/env bash
# cron/navidrome-update-openwrt-ash, run with bash --posix (busybox is not
# needed) on a copy whose /mnt/sdb1 and /etc/init.d/navidrome point to
# scratch. wget calls have a time limit; the archive goes to $BASE (the
# script's own disk, not RAM /tmp); a failed download leaves no archive
# behind and the deployed binary and ID untouched. The archive is deployed
# only from the release's own download path and when it matches the
# release's navidrome_checksums.txt.
. "$(dirname "$0")/lib.sh"

fixtures="$(cd "$(dirname "$0")/fixtures" && pwd)"
base="$WORK/mnt"
script="$(patched cron/navidrome-update-openwrt-ash \
	"s|^BASE=/mnt/sdb1$|BASE=\"$base\"|" \
	"s|/etc/init.d/navidrome|$STUBS/navidrome-init|g")" || exit 1

mkdir -p "$WORK/release" "$WORK/log"
printf 'new binary\n' > "$WORK/release/navidrome"
tar -czf "$WORK/release.tar.gz" -C "$WORK/release" navidrome

stub pidof 'exit 0'
stub sync 'exit 0'
stub sleep 'exit 0'
stub navidrome-init 'printf "%s\n" "$1" >> "$LOG/init"'
# wget stub, by URL (last argument): the API request answers $RELEASE_JSON,
# navidrome_checksums.txt answers $SUMS_FILE (SUMS_FAIL: fails), anything
# else is the download to "-O FILE". HANG makes the API request hang unless
# a timeout (-T) is given; DL_FAIL writes part of the file and fails.
stub wget 'out=; timeout=; prev=; url=
for a; do
	[[ "$prev" == -O ]] && out="$a"
	[[ "$prev" == -T ]] && timeout="$a"
	prev="$a"
	url="$a"
done
if [[ "$url" == */navidrome_checksums.txt ]]; then
	printf "%s\n" "$url" > "$LOG/sums.url"
	[[ -n "$SUMS_FAIL" ]] && exit 1
	cat "$SUMS_FILE"
elif [[ "$out" == - ]]; then
	if [[ -n "$HANG" ]]; then
		[[ -n "$timeout" ]] && exit 1
		exec "'"$SLEEP_BIN"'" 20
	fi
	cat "$RELEASE_JSON"
else
	printf "%s\n" "$out" > "$LOG/download.target"
	[[ -n "$DL_FAIL" ]] && { printf partial > "$out"; exit 1; }
	cp "$RELEASE_TARBALL" "$out"
fi'

# mv stub: MV_FAIL makes the binary swap fail after navidrome was stopped.
stub mv '[[ -n "$MV_FAIL" ]] && exit 1
exec "'"$SAFE"'/mv" "$@"'

reset_base() {
	rm -rf "$base" "$WORK/tmp" "$WORK/log/init" "$WORK/log/download.target" "$WORK/log/sums.url"
	mkdir -p "$base/navidrome" "$base/Music" "$WORK/tmp"
	printf 'old binary\n' > "$base/navidrome/navidrome"
	: > "$base/navidrome/navidrome.db"
	: > "$base/navidrome/navidrome.toml"
	printf 'v0.98.0\n' > "$base/ID"
}

# The release's checksum file: the real sha256 of the test tarball, or
# (BAD) one that does not match it.
sums() {
	local sum
	sum="$(sha256sum "$WORK/release.tar.gz" | cut -d ' ' -f 1)"
	[[ "$1" == BAD ]] && sum="$(printf '%s' "$sum" | tr '0-9a-f' 'f0-9a-e')"
	printf '%s  navidrome_0.99.0_linux_arm64.tar.gz\n%s  navidrome_0.99.0_linux_amd64.tar.gz\n' "$sum" "$sum" > "$WORK/sums.txt"
}

run_update() {
	env RELEASE_JSON="${RELEASE_JSON:-$fixtures/navidrome-release.json}" SUMS_FILE="$WORK/sums.txt" RELEASE_TARBALL="$WORK/release.tar.gz" LOG="$WORK/log" TMPDIR="$WORK/tmp" "$@" \
		"$TIMEOUT_BIN" 10 "$BASH_BIN" --posix "$script" > "$WORK/out" 2>&1
}

reset_base
sums
run_update
rc=$?
check 'update: checksums read from the release download path' grep -qx 'https://github.com/navidrome/navidrome/releases/download/v0.99.0/navidrome_checksums.txt' "$WORK/log/sums.url"
check "update: exit 0 (got $rc)" test "$rc" -eq 0
check 'update: new binary deployed' grep -qx 'new binary' "$base/navidrome/navidrome"
check 'update: ID is the new tag' grep -qx 'v0.99.0' "$base/ID"
check 'update: archive downloaded to $BASE (the disk), not $TMPDIR' test "$(cat "$WORK/log/download.target")" = "$base/navidrome.tar.gz"
check 'update: archive removed, $TMPDIR untouched' test ! -e "$base/navidrome.tar.gz" -a -z "$(ls -A "$WORK/tmp")"

# The deployed tag is the latest release: nothing downloaded or stopped.
reset_base
printf 'v0.99.0\n' > "$base/ID"
run_update
rc=$?
check "same release: exit 0 (got $rc)" test "$rc" -eq 0
check 'same release: nothing downloaded' test ! -e "$WORK/log/download.target"
check 'same release: navidrome not stopped' bash -c '! grep -qs stop "$1"' _ "$WORK/log/init"
check 'same release: old binary in place' grep -qx 'old binary' "$base/navidrome/navidrome"

# No ID file yet (first run): the latest release is deployed.
reset_base
rm -f "$base/ID"
run_update
rc=$?
check "first run without ID: exit 0 (got $rc)" test "$rc" -eq 0
check 'first run without ID: new binary deployed' grep -qx 'new binary' "$base/navidrome/navidrome"
check 'first run without ID: ID written' grep -qx 'v0.99.0' "$base/ID"

reset_base
run_update HANG=1
rc=$?
check "API does not answer: run ends on its own, exit 0 (got $rc)" test "$rc" -eq 0
check 'API does not answer: ID unchanged' grep -qx 'v0.98.0' "$base/ID"

reset_base
run_update DL_FAIL=1
rc=$?
check "download fails: exit status not 0 (got $rc)" test "$rc" -ne 0
check 'download fails: no partial archive left' test ! -e "$base/navidrome.tar.gz" -a -z "$(ls -A "$WORK/tmp")"
check 'download fails: binary and ID unchanged' grep -qx 'v0.98.0' "$base/ID"
check 'download fails: navidrome not stopped' bash -c '! grep -qs stop "$1"' _ "$WORK/log/init"

# A failure after "init.d stop" must not leave navidrome down until the
# next cron run: the old binary stays (or is put back) and it is started.
reset_base
run_update MV_FAIL=1
rc=$?
check "swap fails: exit status not 0 (got $rc)" test "$rc" -ne 0
check 'swap fails: old binary in place' grep -qx 'old binary' "$base/navidrome/navidrome"
check 'swap fails: ID unchanged' grep -qx 'v0.98.0' "$base/ID"
check "swap fails: navidrome started again (init log: $(tr '\n' ' ' < "$WORK/log/init" 2>/dev/null))" \
	test "$(tr '\n' ' ' < "$WORK/log/init" 2>/dev/null)" = 'stop start '
check 'swap fails: no archive left' test ! -e "$base/navidrome.tar.gz"

# A rejected download: exit 1, nothing deployed, navidrome never stopped,
# no archive left. $1 describes the case.
rejected() {
	local rc="$2"
	check "$1: exit 1 (got $rc)" test "$rc" -eq 1
	check "$1: old binary in place" grep -qx 'old binary' "$base/navidrome/navidrome"
	check "$1: ID unchanged" grep -qx 'v0.98.0' "$base/ID"
	check "$1: navidrome not stopped" bash -c '! grep -qs stop "$1"' _ "$WORK/log/init"
	check "$1: no archive left" test ! -e "$base/navidrome.tar.gz"
}

reset_base
sums BAD
run_update
rejected 'checksum does not match' $?
check 'checksum does not match: says so' grep -q 'does not match navidrome_checksums.txt' "$WORK/out"

reset_base
sums
run_update SUMS_FAIL=1
rejected 'checksum file not available' $?

reset_base
printf 'deadbeef  some-other-file.tar.gz\n' > "$WORK/sums.txt"
run_update
rejected 'no checksum line for the asset' $?

# Asset URLs that are not right under the release's download path.
for url in 'https://example.com/navidrome_0.99.0_linux_amd64.tar.gz' \
	'https://github.com/navidrome/navidrome/releases/download/v0.99.0/../../../../other/repo/releases/download/v1/navidrome_0.99.0_linux_amd64.tar.gz'; do
	sed "s|https://[^\"]*_linux_amd64\.tar\.gz|$url|" "$fixtures/navidrome-release.json" > "$WORK/release-off.json"
	reset_base
	sums
	RELEASE_JSON="$WORK/release-off.json" run_update
	rejected "asset URL off the release path ($url)" $?
	check "asset URL off the release path ($url): nothing downloaded" test ! -e "$WORK/log/download.target"
done

# A tag that walks out of the release path, with an asset URL built under it.
tag='v0.99.0/../../../../other/repo/releases/download/v1'
sed -e "s|\"tag_name\": \"v0.99.0\"|\"tag_name\": \"$tag\"|" \
	-e "s|https://[^\"]*_linux_amd64\.tar\.gz|https://github.com/navidrome/navidrome/releases/download/$tag/navidrome_0.99.0_linux_amd64.tar.gz|" \
	"$fixtures/navidrome-release.json" > "$WORK/release-tag.json"
reset_base
sums
RELEASE_JSON="$WORK/release-tag.json" run_update
rejected 'tag with a path in it' $?
check 'tag with a path in it: nothing downloaded' test ! -e "$WORK/log/download.target"

done_testing
