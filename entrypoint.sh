#!/usr/bin/env bash
# ============================================================================
#  Boot sequence for Open WebUI on Hugging Face Spaces (public Space,
#  private bucket):
#    1. Verify all required secrets exist (fail fast, never print values)
#    2. Build the Litestream config at runtime (secrets never live in repo)
#    3. Restore webui.db (logins + chats) from the bucket if disk is fresh
#    4. Run Open WebUI *under* Litestream -> every change streams to S3,
#       with a final sync on shutdown/sleep/restart
# ============================================================================
set -euo pipefail

log() { printf '[persist] %s\n' "$*"; }

# ---------- 1. Required Space secrets (values are never echoed) ------------
: "${S3_ACCESS_KEY_ID:?Missing Space secret S3_ACCESS_KEY_ID}"
: "${S3_SECRET_ACCESS_KEY:?Missing Space secret S3_SECRET_ACCESS_KEY}"
: "${S3_BUCKET_NAME:?Missing Space secret S3_BUCKET_NAME}"
: "${S3_REGION_NAME:?Missing Space secret S3_REGION_NAME (e.g. us-east-1)}"
: "${S3_ENDPOINT_URL:?Missing Space secret S3_ENDPOINT_URL (e.g. https://s3.us-east-1.amazonaws.com)}"
: "${WEBUI_SECRET_KEY:?Missing Space secret WEBUI_SECRET_KEY - without a fixed key every restart logs everyone out}"

# ---------- 2. Bucket layout ------------------------------------------------
#   s3://$S3_BUCKET_NAME/openwebui/data/webui.db/   <- database replica
#   s3://$S3_BUCKET_NAME/openwebui/data/uploads/    <- file uploads (native S3)
BUCKET_PREFIX="${BUCKET_PREFIX:-openwebui/data}"
DB_REPLICA_PATH="${BUCKET_PREFIX}/webui.db"
export S3_KEY_PREFIX="${S3_KEY_PREFIX:-${BUCKET_PREFIX}/uploads}"

DATA_DIR="${DATA_DIR:-/app/backend/data}"
DB_PATH="${DATA_DIR}/webui.db"
mkdir -p "$DATA_DIR"

# ---------- Litestream config, generated at runtime ------------------------
LS_CONFIG=/tmp/litestream.yml
{
  echo "access-key-id: ${S3_ACCESS_KEY_ID}"
  echo "secret-access-key: ${S3_SECRET_ACCESS_KEY}"
  echo "dbs:"
  echo "  - path: ${DB_PATH}"
  echo "    replicas:"
  echo "      - type: s3"
  echo "        bucket: ${S3_BUCKET_NAME}"
  echo "        path: ${DB_REPLICA_PATH}"
  echo "        region: ${S3_REGION_NAME}"
  echo "        endpoint: ${S3_ENDPOINT_URL}"
  if [ "${S3_FORCE_PATH_STYLE:-false}" = "true" ]; then
    echo "        force-path-style: true"
  fi
  echo "        sync-interval: 1s"
  echo "        snapshot-interval: 6h"
  echo "        retention: 72h"
} > "$LS_CONFIG"
chmod 600 "$LS_CONFIG"

# ---------- Auto-harden a public Space -------------------------------------
# If the admin account is seeded from secrets and you didn't explicitly set
# ENABLE_SIGNUP, lock public sign-ups so strangers can't register.
if [ -n "${WEBUI_ADMIN_EMAIL:-}" ] && [ -n "${WEBUI_ADMIN_PASSWORD:-}" ]; then
  if [ -z "${ENABLE_SIGNUP:-}" ]; then
    export ENABLE_SIGNUP=false
    log "Admin is seeded from secrets -> public sign-ups disabled (ENABLE_SIGNUP=false)."
  fi
else
  log "NOTE: WEBUI_ADMIN_EMAIL/PASSWORD not set. First account to sign up becomes admin."
  log "      Set them as secrets, or create your account fast and then set ENABLE_SIGNUP=false."
fi

# ---------- 3. Restore on (re)start -----------------------------------------
if [ -f "$DB_PATH" ]; then
  # The local copy is always >= the bucket copy (single writer), never overwrite it.
  log "Local database found -> keeping it (already newest). Replication resumes."
else
  log "Fresh disk detected -> restoring from s3://${S3_BUCKET_NAME}/${DB_REPLICA_PATH} ..."
  litestream restore -if-replica-exists -config "$LS_CONFIG" "$DB_PATH"
  if [ -f "$DB_PATH" ]; then
    log "Restore complete -> all logins and chats are back."
  else
    log "No backup in bucket yet (first ever boot). Starting fresh; backups begin now."
  fi
fi

# ---------- 4. Run Open WebUI under continuous replication ------------------
cd /app/backend
log "Starting Open WebUI (uploads -> s3://${S3_BUCKET_NAME}/${S3_KEY_PREFIX})"
log "Litestream: sync ~1s | snapshots 6h | retention 72h | final sync on shutdown."
exec litestream replicate -config "$LS_CONFIG" -exec "bash start.sh"
