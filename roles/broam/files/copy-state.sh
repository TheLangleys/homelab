#!/bin/sh
# Stops Broam, copies its state to a new directory and checks the copy, as https://wyrd.foo/docs/broam/update-from-0-1
# says. The old directory is only read, and the log of the old container is saved beside it. When the copy is good, Broam stays stopped, so the next version starts on the
# state that was copied. When anything fails, the old Broam is started again on its own state.
#   copy-state.sh <old state dir> <new state dir> <image about to start, already pulled> <running container, or ''>
set -eu

old=$1
new=$2
image=$3
running_container=$4
partial=

umask 077

finish() {
    status=$?
    trap - EXIT
    if [ "$status" -ne 0 ]; then
        [ -z "$partial" ] || rm -rf -- "$partial"
        [ -z "$running_container" ] || docker start "$running_container" >/dev/null
    fi
    exit "$status"
}
trap finish EXIT
trap 'exit 1' HUP INT TERM

if [ -n "$running_container" ]; then
    docker stop --time 30 "$running_container" >/dev/null
    # Replacing the container deletes its log.
    docker logs --timestamps "$running_container" >"$old-$(date -u +%Y%m%dT%H%M%SZ).log" 2>&1
fi

# A copy from an earlier run is used only when it still has what the old directory has.
copy=$new
if [ ! -e "$new/broam.db" ]; then
    partial=$(mktemp -d "$new.incomplete-XXXXXXXX")
    cp -a "$old/." "$partial/"
    copy=$partial
fi

if ! diff -rq -x '*-shm' "$old" "$copy"; then
    echo "$copy is NOT what $old has now. Move it away, or set another broam_data, and apply again." >&2
    exit 1
fi
echo "The copy is up to date."

docker run --rm --network none --user "$(stat -c %u:%g "$copy")" --volume "$copy:/new:ro" --entrypoint node "$image" -e '
  const { DatabaseSync } = require("node:sqlite");
  require("node:fs").cpSync("/new", "/tmp/state", { recursive: true });
  for (const file of ["broam.db", "turns.db"]) {
    const db = new DatabaseSync("/tmp/state/" + file, { readOnly: true });
    if (db.prepare("SELECT count(*) AS tables FROM sqlite_schema").get().tables === 0) throw new Error(file + " is empty");
    const result = db.prepare("PRAGMA integrity_check").get().integrity_check;
    console.log(file, result);
    if (result !== "ok") process.exitCode = 1;
  }'

# In one step, so a directory with this name always has a whole, checked copy. It replaces only an empty one.
if [ -n "$partial" ]; then
    mv -T -- "$partial" "$new"
fi
