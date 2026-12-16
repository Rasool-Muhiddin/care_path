#!/usr/bin/env bash
# /usr/local/bin/axon-backup.sh  — نسخة احتياطية يومية لقاعدة PostgreSQL + الرسائل الصوتية
# Daily backup of the Axon PostgreSQL DB and chat voice notes:
#   - local copies in /var/backups/axon, kept KEEP_DAYS (14) days
#   - off-site copy in Cloudflare R2: s3://$R2_BUCKET/axon/db/ and axon/voice/
#     (bucket lifecycle rule deletes axon/ objects after 30 days)
# DB settings: /etc/axon/axon.env (root:axon 640).
# R2 settings: /etc/axon/axon-backup.env (root:axon 640; template deploy/axon-backup.env.example):
#   R2_ACCOUNT_ID, R2_BUCKET, AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY
# Without that file the backup stays local only (warning in the journal). With it, a failed
# upload makes the script (and axon-backup.service) fail; the local copy is kept either way.
# Run by axon-backup.timer as user axon. Manual run: sudo systemctl start axon-backup.service
set -euo pipefail

ENV_FILE=/etc/axon/axon.env
R2_ENV_FILE=/etc/axon/axon-backup.env
BACKUP_DIR=/var/backups/axon
KEEP_DAYS=14
R2_PREFIX=axon

set -a; source "$ENV_FILE"; set +a
mkdir -p "$BACKUP_DIR"
umask 077

STAMP=$(date -u +%Y%m%d-%H%M%S)
OUT="$BACKUP_DIR/axon-$STAMP.sql.gz"

PGPASSWORD="$DB_PASSWORD" pg_dump \
  -h "${DB_HOST:-127.0.0.1}" -p "${DB_PORT:-5432}" -U "$DB_USER" \
  --no-owner --clean --if-exists "$DB_NAME" | gzip -9 > "$OUT"

# تأكد أن الملف سليم وغير فارغ
gzip -t "$OUT"
[ "$(stat -c%s "$OUT")" -gt 1024 ] || { echo "backup too small: $OUT" >&2; exit 1; }

# حذف ما هو أقدم من KEEP_DAYS
find "$BACKUP_DIR" -name 'axon-*.sql.gz' -mtime +"$KEEP_DAYS" -delete
echo "backup ok: $OUT"

# Chat voice notes (not in pg_dump). Same retention as the DB dumps, so
# audio of deleted patients also leaves the backups after KEEP_DAYS.
VOICE_PARENT=/var/www/axon/private
VOICE_TAR="$BACKUP_DIR/voice-$STAMP.tar"
if [ -d "$VOICE_PARENT/voice" ]; then
  tar -C "$VOICE_PARENT" -cf "$VOICE_TAR" voice
  tar -tf "$VOICE_TAR" >/dev/null
  echo "voice backup ok: $VOICE_TAR"
fi
find "$BACKUP_DIR" -name 'voice-*.tar' -mtime +"$KEEP_DAYS" -delete

# ---------------------------------------------------------------------------
# Off-site copy to Cloudflare R2
# ---------------------------------------------------------------------------
if [ ! -f "$R2_ENV_FILE" ]; then
  echo "WARNING: $R2_ENV_FILE missing: backup is local only (no off-site copy)" >&2
  exit 0
fi

# Read only these four keys. The file is never sourced, so a typo in it can't make
# bash echo a secret into the journal.
while IFS='=' read -r key value || [ -n "$key" ]; do
  value="${value%$'\r'}"; value="${value#\"}"; value="${value%\"}"
  case "$key" in
    R2_ACCOUNT_ID|R2_BUCKET|AWS_ACCESS_KEY_ID|AWS_SECRET_ACCESS_KEY) export "$key=$value" ;;
  esac
done < "$R2_ENV_FILE"
for v in R2_ACCOUNT_ID R2_BUCKET AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY; do
  [ -n "${!v:-}" ] || { echo "$v is empty in $R2_ENV_FILE: no off-site copy" >&2; exit 1; }
done

export AWS_DEFAULT_REGION=auto
# Recent awscli versions add CRC checksums R2 may reject; only send them when required.
export AWS_REQUEST_CHECKSUM_CALCULATION=when_required
export AWS_RESPONSE_CHECKSUM_VALIDATION=when_required
ENDPOINT="https://${R2_ACCOUNT_ID}.r2.cloudflarestorage.com"

# set -e: each "r2 upload ok" line is reached only if the aws command before it succeeded.
aws s3 cp "$OUT" "s3://$R2_BUCKET/$R2_PREFIX/db/$(basename "$OUT")" \
  --endpoint-url "$ENDPOINT" --only-show-errors
echo "r2 upload ok: $R2_PREFIX/db/$(basename "$OUT")"

if [ -f "$VOICE_TAR" ]; then
  aws s3 cp "$VOICE_TAR" "s3://$R2_BUCKET/$R2_PREFIX/voice/$(basename "$VOICE_TAR")" \
    --endpoint-url "$ENDPOINT" --only-show-errors
  echo "r2 upload ok: $R2_PREFIX/voice/$(basename "$VOICE_TAR")"
fi
