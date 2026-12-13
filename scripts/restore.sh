#!/usr/bin/env bash
# Restore a backup made by backup.sh:  ./scripts/restore.sh backups/db-XXXX.dump.gpg backups/files-XXXX.tgz.gpg
# Practise this on a test server; an untested backup is not a backup.
set -euo pipefail
cd "$(dirname "$0")/.."
# Read only the value needed: `source .env` breaks on values with spaces or symbols.
BACKUP_PASSPHRASE=$(sed -n 's/^BACKUP_PASSPHRASE=//p' .env)
: "${BACKUP_PASSPHRASE:?set BACKUP_PASSPHRASE in .env}"
db="$1"; files="$2"
docker compose stop app worker
gpg --batch --decrypt --passphrase "$BACKUP_PASSPHRASE" "$db" \
  | docker compose exec -T db pg_restore -U teampath_owner -d teampath --clean --if-exists
gpg --batch --decrypt --passphrase "$BACKUP_PASSPHRASE" "$files" \
  | docker compose run --rm --no-deps -T --entrypoint tar worker -C /data -xzf -
docker compose start app worker
echo "restored"
