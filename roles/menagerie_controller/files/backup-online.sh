#!/usr/bin/env bash
set -euo pipefail
umask 077

volume=$1
deployment=$2
bucket=$3
recipient=$4
age_binary=$5

mount=$(docker volume inspect --format '{{if eq .Driver "local"}}{{.Mountpoint}}{{end}}' "$volume")
test -n "$mount"
state="$mount/state"
if [[ ! -d "$state" || -L "$state" ]]; then
    echo "Menagerie state directory is unavailable" >&2
    exit 1
fi
for file in "$state/menagerie.db" "$state/controller-key" "$deployment/compose.yml" "$deployment/config/config.yml"; do
    if [[ ! -f "$file" || -L "$file" ]]; then
        printf 'Required backup file is missing or a symlink: %s\n' "$file" >&2
        exit 1
    fi
done

staging=$(mktemp -d "${RUNTIME_DIRECTORY:?}/run.XXXXXXXX")
trap 'rm -rf -- "${staging:?}"' EXIT
mkdir -p "$staging/snapshot/state" "$staging/snapshot/config"

database="$staging/snapshot/state/menagerie.db"
sqlite3 -batch -bail -readonly -cmd '.timeout 30000' "$state/menagerie.db" ".backup '$database'"
# The live database uses WAL. Make the snapshot self-contained before archiving it.
sqlite3 -batch -bail "$database" 'PRAGMA journal_mode=DELETE;' >/dev/null
if [[ $(sqlite3 -batch -bail -readonly "$database" 'PRAGMA integrity_check;') != ok ]]; then
    echo "Menagerie database backup failed its SQLite integrity check" >&2
    exit 1
fi
chown --reference="$state/menagerie.db" "$database"
chmod 0600 "$database"
cp -p -- "$state/controller-key" "$staging/snapshot/state/controller-key"
cp -p -- "$deployment/compose.yml" "$staging/snapshot/compose.yml"
cp -p -- "$deployment/config/config.yml" "$staging/snapshot/config/config.yml"

archive="$staging/menagerie.tar.gz.age"
tar -C "$staging/snapshot" -czf - state config compose.yml |
    "$age_binary" --recipient "$recipient" --output "$archive"

name="controller/$(date -u +%Y-%m-%dT%H%M%SZ).tar.gz.age"
remote="b2:$bucket"
config="${CREDENTIALS_DIRECTORY:?}/b2.conf"
# Pass the bucket and object separately to avoid looking up the prefix as a file.
# If the name already exists, leave it intact and verify the downloaded bytes below.
rclone --config "$config" --ignore-existing rc --loopback operations/copyfile \
    "srcFs=$staging" "srcRemote=${archive##*/}" "dstFs=$remote" "dstRemote=$name" >/dev/null
rclone --config "$config" rc --loopback operations/copyfile \
    "srcFs=$remote" "srcRemote=$name" "dstFs=$staging" dstRemote=download.age >/dev/null
if ! cmp -s -- "$archive" "$staging/download.age"; then
    echo "The encrypted Menagerie backup downloaded from B2 differs from the upload" >&2
    exit 1
fi
checksum=$(sha256sum < "$archive")
size=$(stat -c %s -- "$archive")
printf 'Verified encrypted Menagerie backup %s/%s sha256=%s bytes=%s\n' "$remote" "$name" "${checksum%% *}" "$size"
