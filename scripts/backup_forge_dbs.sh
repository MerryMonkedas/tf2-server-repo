#!/usr/bin/env bash
# =============================================================================
# [AU] The Forge — Safe Online Daily SQLite Backup Script
# -----------------------------------------------------------------------------
# Uses `sqlite3 .backup` so live TF2 databases (economy, cosmetics, blueprints,
# clientprefs) are snapshotted safely without locking or corrupting mid-write.
#
# Usage:
#   sudo bash backup_forge_dbs.sh [optional_sqlite_dir]
#
# Recommended daily cron (04:30 AM):
#   30 4 * * * /usr/local/bin/backup_forge_dbs.sh >> /var/log/forge-db-backup.log 2>&1
# =============================================================================

set -euo pipefail

BACKUP_ROOT="${BACKUP_ROOT:-/var/backups/forge-tf2}"
RETENTION_DAYS="${RETENTION_DAYS:-14}"
STAMP="$(date +%Y-%m-%d_%H%M%S)"

if ! command -v sqlite3 >/dev/null 2>&1; then
    echo "[ForgeBackup] ERROR: sqlite3 CLI not found. Install with: sudo apt-get update && sudo apt-get install -y sqlite3" >&2
    exit 1
fi

SQLITE_DIR="${1:-}"
if [[ -z "$SQLITE_DIR" ]]; then
    # Auto-detect Pterodactyl TF2 sqlite directory
    SQLITE_DIR="$(find /var/lib/pterodactyl/volumes -maxdepth 6 -type d -path "*/tf/addons/sourcemod/data/sqlite" 2>/dev/null | head -n 1 || true)"
fi

if [[ -z "$SQLITE_DIR" || ! -d "$SQLITE_DIR" ]]; then
    echo "[ForgeBackup] ERROR: Could not locate TF2 addons/sourcemod/data/sqlite directory. Pass it explicitly as argument 1." >&2
    exit 1
fi

DEST_DIR="${BACKUP_ROOT}/${STAMP}"
mkdir -p "$DEST_DIR"

count=0
shopt -s nullglob
for db in "${SQLITE_DIR}"/*.sq3; do
    base="$(basename "$db")"
    tmp_out="${DEST_DIR}/${base}"
    sqlite3 "$db" ".timeout 5000" ".backup '${tmp_out}'"
    gzip -9 "$tmp_out"
    count=$((count + 1))
done
shopt -u nullglob

if [[ "$count" -eq 0 ]]; then
    echo "[ForgeBackup] WARNING: No .sq3 files found in ${SQLITE_DIR}"
    rmdir "$DEST_DIR" 2>/dev/null || true
    exit 0
fi

# Prune backup folders older than RETENTION_DAYS
find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d -mtime +"$RETENTION_DAYS" -exec rm -rf {} +

echo "[ForgeBackup] ${STAMP} — Backed up ${count} SQLite database(s) from ${SQLITE_DIR} -> ${DEST_DIR} (retention: ${RETENTION_DAYS}d)"
