#!/bin/sh
# Stops a service's container, archives its state directory and starts it again. The container is started again
# whether or not the archive was made. Prints the archive's path. Used by roles wyrd (the Wyrwood controller),
# kynes and kiroshi.
#   backup-state.sh <state dir> <backup dir> <version about to start> <archives to keep> <running container, or ''>
set -eu

state_dir=$1
backup_dir=$2
version=$3
keep=$4
running_container=$5

umask 077
archive=$(mktemp "$backup_dir/state-$(date -u +%Y%m%dT%H%M%SZ)-before-$version-XXXXXXXX.tar.gz.incomplete")

finish() {
    status=$?
    trap - EXIT
    # A partial archive first: it may be what filled the disk the service needs to start.
    rm -f -- "$archive" || status=1
    if [ -n "$running_container" ]; then
        docker start "$running_container" >/dev/null || status=1
    fi
    exit "$status"
}
trap finish EXIT
trap 'exit 1' HUP INT TERM

# Stopped, so the state is consistent.
if [ -n "$running_container" ]; then
    docker stop --time 30 "$running_container" >/dev/null
fi

tar --create --gzip --acls --xattrs --numeric-owner --file "$archive" --directory "$state_dir" .
tar --compare --gzip --acls --xattrs --numeric-owner --file "$archive" --directory "$state_dir"
backup=${archive%.incomplete}
mv -- "$archive" "$backup"

# The names start with the time, so they sort oldest first.
ls -- "$backup_dir"/state-*.tar.gz | head -n "-$keep" | xargs -r rm -f --

printf '%s\n' "$backup"
