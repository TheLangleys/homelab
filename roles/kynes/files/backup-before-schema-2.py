#!/usr/bin/python3
"""Save a verified schema-1 database before Compose starts the migrating image."""

import os
import sqlite3
import subprocess
import sys
from contextlib import closing
from pathlib import Path
from tempfile import NamedTemporaryFile


def schema_version(database):
    return database.execute("PRAGMA user_version").fetchone()[0]


def backup_database(database_path, backup_path):
    backup_path.parent.mkdir(mode=0o700, exist_ok=True)
    with NamedTemporaryFile(dir=backup_path.parent, delete=False) as temp_file:
        staged = Path(temp_file.name)
    try:
        with closing(sqlite3.connect(database_path.as_uri() + "?mode=ro", uri=True)) as source:
            if schema_version(source) != 1:
                raise RuntimeError("Expected schema 1 after stopping Kynes")
            with closing(sqlite3.connect(staged)) as backup:
                source.backup(backup)
                if schema_version(backup) != 1 or backup.execute("PRAGMA integrity_check").fetchall() != [("ok",)]:
                    raise RuntimeError("Kynes backup did not pass its integrity check")
        os.replace(staged, backup_path)
    finally:
        staged.unlink(missing_ok=True)


def main(database_path, backup_path, image):
    if not database_path.exists():
        return
    with closing(sqlite3.connect(database_path.as_uri() + "?mode=ro", uri=True)) as database:
        if schema_version(database) != 1:
            return

    # Resolve the image while the old service is still available.
    if subprocess.run(["docker", "image", "inspect", image], capture_output=True).returncode:
        subprocess.run(["docker", "pull", image], check=True, stdout=sys.stderr)

    running_container = subprocess.check_output(
        ["docker", "ps", "--filter", "name=^/kynes$", "--format", "{{.ID}}"], text=True
    ).strip()
    try:
        if running_container:
            subprocess.run(["docker", "stop", "--time", "30", running_container], check=True, stdout=sys.stderr)
        backup_database(database_path, backup_path)
    except Exception:
        if running_container:
            subprocess.run(["docker", "start", running_container], check=True, stdout=sys.stderr)
        raise

    # Leave the writer stopped until Compose replaces it so the backup includes its last writes.
    print(f"Verified Kynes schema-1 backup at {backup_path}")


if __name__ == "__main__":
    main(Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3])
