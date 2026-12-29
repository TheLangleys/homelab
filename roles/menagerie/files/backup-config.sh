#!/bin/sh
set -eu

backup_dir=$1
project_dir=$2
shift 2

umask 077
archive=$(mktemp "$backup_dir/menagerie-config-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXXXX.tar.gz.incomplete")
trap 'rm -f -- "$archive"' EXIT
trap 'exit 1' HUP INT TERM

tar --create --gzip --acls --xattrs --numeric-owner --file "$archive" --directory "$project_dir" -- "$@"
tar --compare --gzip --acls --xattrs --numeric-owner --file "$archive" --directory "$project_dir"
backup=${archive%.incomplete}
mv -- "$archive" "$backup"
printf '%s\n' "$backup"
