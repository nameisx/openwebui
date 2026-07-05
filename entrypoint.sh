#!/usr/bin/env bash
# ============================================================================
#  Open WebUI on HF Spaces, persisted to an HF Storage Bucket.
#  Bucket layout:   <bucket>/openwebui/data/webui.db   (logins + all chats)
#                   <bucket>/openwebui/data/uploads/   (file uploads)
#
#  Boot:     restore data from the bucket if the disk is fresh
#  Running:  consistent SQLite snapshot + sync every BACKUP_INTERVAL seconds
#  Shutdown: final backup so restarts/rebuilds/sleep lose nothing
#
#  Bucket access is auto-detected:
#    1) mounted volume at $BUCKET_MOUNT  (Space volume mount — no token)
#    2) `hf buckets sync` with HF_TOKEN  (just one secret)
# ============================================================================
set -uo pipefail

log() { printf '[persist] %s\n' "$*"; }

# ---------- required secret -------------------------------------------------
: "${WEBUI_SECRET_KEY:?Missing Space secret WEBUI_SECRET_KEY - any long random string. Without a fixed key every restart logs everyone out}"

# ---------- settings (override via Space variables if needed) ---------------
HF_BUCKET="${HF_BUCKET:-johnwick3690/openwebui}"
BUCKET_PREFIX="${BUCKET_PREFIX:-openwebui/data}"
BUCKET_MOUNT="${BUCKET_MOUNT:-/bucket}"
BACKUP_INTERVAL="${BACKUP_INTERVAL:-60}"
DATA_DIR="${DATA_DIR:-/app/backend/data}"
DB_PATH="${DATA_DIR}/webui.db"
REMOTE="hf://buckets/${HF_BUCKET}/${BUCKET_PREFIX}"
mkdir -p "$DATA_DIR"

# ---------- pick a bucket backend -------------------------------------------
BACKEND=""
DEST="${BUCKET_MOUNT}/${BUCKET_PREFIX}"
if [ -d "$BUCKET_MOUNT" ] && touch "${BUCKET_MOUNT}/.rw_probe" 2>/dev/null; then
  rm -f "${BUCKET_MOUNT}/.rw_probe"
  BACKEND="mount"
  log "Bucket found mounted at ${BUCKET_MOUNT} (platform volume - no token needed)."
elif [ -n "${HF_TOKEN:-}" ]; then
  BACKEND="cli"
  log "Using hf CLI sync to ${REMOTE} (auth via HF_TOKEN secret)."
else
  log "ERROR: I can't reach bucket ${HF_BUCKET}. Do ONE of these, then restart:"
  log "  A) Add a Space secret HF_TOKEN = a Write token from hf.co/settings/tokens"
  log "  B) Mount the bucket into this Space at ${BUCKET_MOUNT}:"
  log "     hf spaces volumes set <user>/<space> -v hf://buckets/${HF_BUCKET}:${BUCKET_MOUNT}"
  exit 1
fi

# ---------- consistent SQLite snapshot (safe while Open WebUI is writing) ---
snapshot_db() {  # $1 = destination file
  [ -f "$DB_PATH" ] || return 1
  python3 - "$DB_PATH" "$1" <<'PY'
import sqlite3, sys
src = sqlite3.connect(sys.argv[1])
dst = sqlite3.connect(sys.argv[2])
with dst:
    src.backup(dst)
dst.close(); src.close()
PY
}

backup_once() {
  if [ "$BACKEND" = "mount" ]; then
    mkdir -p "$DEST/uploads" 2>/dev/null
    if snapshot_db "$DEST/.webui.db.tmp" 2>/dev/null; then
      mv -f "$DEST/.webui.db.tmp" "$DEST/webui.db" 2>/dev/null \
        || { cp -f "$DEST/.webui.db.tmp" "$DEST/webui.db" && rm -f "$DEST/.webui.db.tmp"; }
    fi
    [ -d "$DATA_DIR/uploads" ] && cp -ru "$DATA_DIR/uploads/." "$DEST/uploads/" 2>/dev/null
  else
    local stage=/tmp/backup-stage
    mkdir -p "$stage"
    snapshot_db "$stage/webui.db" 2>/dev/null || return 0
    hf buckets sync "$stage" "$REMOTE" >/dev/null 2>&1 \
      || log "warn: database sync failed - will retry in ${BACKUP_INTERVAL}s"
    [ -d "$DATA_DIR/uploads" ] \
      && hf buckets sync "$DATA_DIR/uploads" "$REMOTE/uploads" >/dev/null 2>&1
  fi
  return 0
}

# ---------- restore on (re)start ---------------------------------------------
if [ -f "$DB_PATH" ]; then
  log "Local database found - keeping it (always newest). Backups resume."
elif [ "$BACKEND" = "mount" ] && [ -f "$DEST/webui.db" ]; then
  log "Fresh disk - restoring from mounted bucket ..."
  cp -f "$DEST/webui.db" "$DB_PATH"
  [ -d "$DEST/uploads" ] && mkdir -p "$DATA_DIR/uploads" \
    && cp -ru "$DEST/uploads/." "$DATA_DIR/uploads/" 2>/dev/null
  log "Restore complete - all logins and chats are back."
elif [ "$BACKEND" = "cli" ]; then
  log "Fresh disk - restoring from ${REMOTE} ..."
  hf buckets sync "$REMOTE" "$DATA_DIR" >/dev/null 2>&1 || true
  if [ -f "$DB_PATH" ]; then
    log "Restore complete - all logins and chats are back."
  else
    log "No backup in bucket yet (first ever boot). Backups begin now."
  fi
else
  log "No backup in bucket yet (first ever boot). Backups begin now."
fi

# ---------- auto-harden a public Space ---------------------------------------
if [ -n "${WEBUI_ADMIN_EMAIL:-}" ] && [ -n "${WEBUI_ADMIN_PASSWORD:-}" ]; then
  if [ -z "${ENABLE_SIGNUP:-}" ]; then
    export ENABLE_SIGNUP=false
    log "Admin is seeded from secrets -> public sign-ups disabled."
  fi
else
  log "NOTE: WEBUI_ADMIN_EMAIL/PASSWORD secrets not set - first sign-up becomes admin."
fi

# ---------- run Open WebUI + backup loop + graceful shutdown -----------------
cd /app/backend
log "Starting Open WebUI. Backups: every ${BACKUP_INTERVAL}s + final sync on shutdown."
bash start.sh &
WEBUI_PID=$!

( while :; do sleep "$BACKUP_INTERVAL"; backup_once; done ) &
LOOP_PID=$!

shutdown() {
  log "Shutdown signal - saving to bucket ..."
  backup_once
  kill -TERM "$WEBUI_PID" 2>/dev/null
  wait "$WEBUI_PID" 2>/dev/null
  backup_once
  kill "$LOOP_PID" 2>/dev/null
  log "Final backup done. Bye."
  exit 0
}
trap shutdown TERM INT

wait "$WEBUI_PID"
CODE=$?
kill "$LOOP_PID" 2>/dev/null
backup_once
exit "$CODE"
