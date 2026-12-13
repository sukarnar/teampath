#!/usr/bin/env bash
# Creates the production .env with fresh secrets and matches it to the Traefik
# already running on this server. Run once on the VPS, from the deploy directory:
#   ./scripts/setup-env.sh
# Values can also be supplied as environment variables (used by CI):
#   APP_DOMAIN SMTP_HOST SMTP_PORT SMTP_USER SMTP_PASSWORD SMTP_FROM
set -euo pipefail
cd "$(dirname "$0")/.."

# Replacing these secrets would lock the app out of its database and make
# encrypted data unreadable, so never overwrite an existing file.
if [ -e .env ]; then
  echo ".env already exists; edit it by hand (nano .env). Nothing was changed." >&2
  exit 1
fi

ask() { # ask VARIABLE "prompt" "default" [secret]
  local value="${!1:-}"
  if [ -z "$value" ] && [ -t 0 ]; then
    if [ "${4:-}" = secret ]; then read -rsp "$2: " value; echo
    else read -rp "$2${3:+ [$3]}: " value; fi
  fi
  value="${value:-$3}"
  if [ -z "$value" ]; then echo "$1 is required." >&2; exit 1; fi
  case "$value" in *"'"*) echo "$1 can't contain a single quote (')." >&2; exit 1 ;; esac
  printf -v "$1" '%s' "$value"
}

ask APP_DOMAIN "Domain for the app, e.g. learn.example.com" ""
APP_DOMAIN="${APP_DOMAIN#https://}"; APP_DOMAIN="${APP_DOMAIN%%/*}"
ask SMTP_HOST "SMTP server" "smtp.hostinger.com"
ask SMTP_PORT "SMTP port (must be a STARTTLS port; 465 is not supported)" "587"
if [ "$SMTP_PORT" = 465 ]; then echo "Use the STARTTLS port, 587." >&2; exit 1; fi
ask SMTP_USER "SMTP user (full mailbox address)" ""
ask SMTP_PASSWORD "SMTP password" "" secret
ask SMTP_FROM "Send emails from" "$SMTP_USER"

# Match the existing Traefik. Defaults are those in Hostinger's Traefik guide.
network=traefik-proxy; entrypoint=websecure; resolver=letsencrypt
traefik=$(docker ps --format '{{.ID}} {{.Image}}' | awk 'tolower($2) ~ /(^|\/)traefik(:|@|$)/ {print $1; exit}')
if [ -n "$traefik" ]; then
  found=$(docker inspect -f '{{range $name, $_ := .NetworkSettings.Networks}}{{println $name}}{{end}}' "$traefik" | sed '/^$/d')
  # Host-mode Traefik can reach every bridge network, so any shared network works.
  if [ "$found" != host ]; then
    if ! grep -qx "$network" <<<"$found"; then network=$(head -n1 <<<"$found"); fi
  fi
  args=$(docker inspect -f '{{range .Config.Cmd}}{{println .}}{{end}}' "$traefik")
  value=$(sed -nE 's/^--entry[pP]oints\.([^.]+)\.address=.*:443(\/tcp)?$/\1/p' <<<"$args" | head -n1); entrypoint=${value:-$entrypoint}
  value=$(sed -nE 's/^--certificates[rR]esolvers\.([^.]+)\..*/\1/p' <<<"$args" | head -n1); resolver=${value:-$resolver}
  echo "Traefik found: network=$network entrypoint=$entrypoint certresolver=$resolver"
else
  echo "WARNING: no running Traefik container found. The site needs one; see DEPLOY-HOSTINGER.md step 1." >&2
fi
docker network inspect "$network" >/dev/null 2>&1 || docker network create "$network" >/dev/null

umask 077
trap 'rm -f .env.new' EXIT
hex() { openssl rand -hex "$1"; }
declare -A set_to=(
  [APP_DOMAIN]="$APP_DOMAIN" [BASE_URL]="https://$APP_DOMAIN"
  [DB_OWNER_PASSWORD]="$(hex 24)" [APP_DB_PASSWORD]="$(hex 24)"
  [SECRET_KEY]="$(hex 32)" [FLET_SECRET_KEY]="$(hex 32)"
  [ENCRYPTION_KEY]="$(openssl rand -base64 32 | tr '+/' '-_')"
  [SMTP_HOST]="$SMTP_HOST" [SMTP_PORT]="$SMTP_PORT" [SMTP_USER]="$SMTP_USER"
  [SMTP_PASSWORD]="'$SMTP_PASSWORD'" [SMTP_FROM]="$SMTP_FROM"
  [TRAEFIK_NETWORK]="$network" [TRAEFIK_ENTRYPOINT]="$entrypoint" [TRAEFIK_CERTRESOLVER]="$resolver"
  [BACKUP_PASSPHRASE]="$(hex 32)"
)
while IFS= read -r line || [ -n "$line" ]; do
  key=${line%%=*}
  if [[ $line =~ ^[A-Z_]+= && -n ${set_to[$key]+x} ]]; then printf '%s=%s\n' "$key" "${set_to[$key]}"
  else printf '%s\n' "$line"; fi
done < .env.example > .env.new
mv .env.new .env
echo "Created .env. Save a copy of ENCRYPTION_KEY and BACKUP_PASSPHRASE in your password manager:"
echo "without them, encrypted data and backups can't be recovered."
