#!/bin/sh
# Stops Broam, copies its state to a new directory and checks the copy, as https://wyrd.foo/docs/broam/update-from-0-1
# says. The old directory is only read, and the log of the old container is saved beside it. When the copy is good,
# Broam stays stopped, so the next version starts on the state that was copied. When anything fails, the old container
# is started again on its own state.
#   copy-state.sh <old state dir> <new state dir> <image about to start, already pulled> <old container, or ''>
set -eu

old=$1
new=$2
image=$3
old_container=$4
partial=
# What the old directory had when it was copied. While it still has that, the old version has not run since.
copied_from=$new.copied-from

umask 077

finish() {
    status=$?
    trap - EXIT
    if [ "$status" -ne 0 ]; then
        [ -z "$partial" ] || rm -rf -- "$partial"
        # Also when it was stopped before: an earlier run can have been interrupted after the copy.
        [ -z "$old_container" ] || docker start "$old_container" >/dev/null
    fi
    exit "$status"
}
trap finish EXIT
trap 'exit 1' HUP INT TERM

old_state() {
    (cd "$old" && find . -type f ! -name '*-shm' -exec sha256sum {} + | sort)
}

# The version of the tables (SQLite's user_version, in the file's header). The new version changes it at its first start.
tables_version() {
    od -An -tx1 -j60 -N4 "$1/broam.db"
}

if [ -n "$old_container" ]; then
    docker stop --time 30 "$old_container" >/dev/null
    # Replacing the container deletes its log.
    docker logs --timestamps "$old_container" >"$old-$(date -u +%Y%m%dT%H%M%SZ).log" 2>&1
fi

if [ -e "$new/broam.db" ]; then
    # An earlier run made this copy, and the new version may have run on it since.
    copy=$new
    if [ ! -e "$copied_from" ] || [ "$(old_state)" != "$(cat "$copied_from")" ]; then
        echo "$old changed after it was copied to $new. To copy it again, move $new away first." >&2
        exit 1
    fi
    echo "The old state is as it was when it was copied."
    compare=$([ "$(tables_version "$old")" != "$(tables_version "$new")" ] || echo yes)
else
    partial=$(mktemp -d "$new.incomplete-XXXXXXXX")
    cp -a "$old/." "$partial/"
    copy=$partial
    compare=yes
fi

# Once the new version has started on the copy, they differ.
if [ -n "$compare" ]; then
    if ! diff -rq -x '*-shm' "$old" "$copy"; then
        echo "$copy is not a whole copy of $old. Move it away to copy again." >&2
        exit 1
    fi
    echo "The copy is up to date."
fi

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
    old_state >"$copied_from"
    mv -T -- "$partial" "$new"
fi
