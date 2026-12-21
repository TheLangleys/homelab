#!/bin/sh
set -eu

backup_dir=$1
volume_name=$2
mountpoint=$3
running_container=$4

umask 077
archive=$(mktemp "$backup_dir/menagerie-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXXXX.tar.gz.incomplete")

finish() {
    status=$?
    trap - EXIT
    if [ -n "$running_container" ]; then
        docker start "$running_container" >/dev/null || status=1
    fi
    rm -f -- "$archive" || status=1
    exit "$status"
}
trap finish EXIT
trap 'exit 1' HUP INT TERM

# Stop the writer so the archive includes a consistent SQLite database and volume.
if [ -n "$running_container" ]; then
    docker stop --time 30 "$running_container" >/dev/null
fi
writers=$(docker ps --filter "volume=$volume_name" --format '{{.Names}}')
if [ -n "$writers" ]; then
    printf 'Menagerie volume is still in use by running containers: %s\n' "$writers" >&2
    exit 1
fi

tar --create --gzip --acls --xattrs --numeric-owner --file "$archive" --directory "$mountpoint" .
tar --compare --gzip --acls --xattrs --numeric-owner --file "$archive" --directory "$mountpoint"
backup=${archive%.incomplete}
mv -- "$archive" "$backup"
printf 'Menagerie volume backup verified: %s\n' "$backup"
