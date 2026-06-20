#!/bin/bash
# cd $HOME/Sites/webexpo && ./sync_from_live.sh
# Optional compatibility flags:
#   ./sync_from_live.sh --skip-download
#   ./sync_from_live.sh --no-live-media
#   ./sync_from_live.sh --no-local-media
#   ./sync_from_live.sh --no-chat-search-refresh

set -euo pipefail

# --------------------------------------------------
# Load .env
# --------------------------------------------------
if [ -f ".env" ]; then
  set -a
  # shellcheck disable=SC1091
  source .env
  set +a
else
  echo "❌ .env file not found in current directory."
  exit 1
fi

# --------------------------------------------------
# Config
# --------------------------------------------------
REMOTE_USER="*****"
REMOTE_HOST="*****"
REMOTE_DB_USER="*****"
REMOTE_DB_NAME="*****"

REMOTE_SQL_BASENAME="webexpo_live"
REMOTE_SQL_PATH="/home/*****/${REMOTE_SQL_BASENAME}.sql"
REMOTE_SQL_GZ_PATH="/home/*****/${REMOTE_SQL_BASENAME}.sql.gz"

LOCAL_PROJECT_DIR="$HOME/Sites/webexpo"
LOCAL_SQL_DIR="${LOCAL_PROJECT_DIR}"
LOCAL_WP_PATH="${LOCAL_PROJECT_DIR}/public"

REMOTE_UPLOADS_PATH="public_html/wp-content/uploads"
LOCAL_UPLOADS_PATH="${LOCAL_WP_PATH}/wp-content/uploads"

REMOTE_URL="https://*****"
LOCAL_URL="https://webexpo.test"

# Defaults for interactive mode
FULL_PROCESS=true
SKIP_DOWNLOAD=false
SYNC_LIVE_MEDIA=true
SYNC_LOCAL_MEDIA=true
CHAT_SEARCH_REFRESH=true

# Optional compatibility flags
for arg in "$@"; do
  case "$arg" in
    --skip-download)
      SKIP_DOWNLOAD=true
      FULL_PROCESS=false
      ;;
    --no-live-media)
      SYNC_LIVE_MEDIA=false
      FULL_PROCESS=false
      ;;
    --no-local-media)
      SYNC_LOCAL_MEDIA=false
      FULL_PROCESS=false
      ;;
    --no-chat-search-refresh)
      CHAT_SEARCH_REFRESH=false
      FULL_PROCESS=false
      ;;
  esac
done

# --------------------------------------------------
# Helpers
# --------------------------------------------------
prompt_yes_no() {
  local question="$1"
  local default="$2"   # YES or NO
  local reply

  if [ "$default" = "YES" ]; then
    read -r -p "$question [YES/no]: " reply
    reply="${reply:-YES}"
  else
    read -r -p "$question [NO/yes]: " reply
    reply="${reply:-NO}"
  fi

  reply=$(echo "$reply" | tr '[:lower:]' '[:upper:]')

  case "$reply" in
    Y|YES) return 0 ;;
    N|NO)  return 1 ;;
    *)
      echo "Invalid answer. Please type YES or NO."
      prompt_yes_no "$question" "$default"
      return $?
      ;;
  esac
}

print_divider() {
  echo "--------------------------------------------------"
}

require_command() {
  local cmd="$1"
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "❌ Required command not found: $cmd"
    exit 1
  fi
}

latest_sql_file() {
  find "${LOCAL_SQL_DIR}" -type f \( -name "webexpo_live_*.sql" -o -name "webexpo_live_*.sql.gz" \) -print0 \
    | xargs -0 ls -t 2>/dev/null \
    | head -n 1
}

wp_cli() {
  local wp_path="$1"
  shift

  # The script exports DB_* for raw mysql; WP-CLI should read wp-config.php.
  (
    unset DB_DATABASE DB_USERNAME DB_PASSWORD DB_HOST DB_PORT DB_SOCKET
    wp --path="${wp_path}" "$@"
  )
}

PRESERVED_OPTIONS_DIR=""
PRESERVED_OPTIONS_TABLE=""
PRESERVED_OPTIONS_SQL_LIST="'webexpo_chat_api_url','webexpo_chat_ask_url','webexpo_chat_assist_url','webexpo_chat_speaker_guide_url','webexpo_chat_refresh_url','webexpo_chat_refresh_token','webexpo_chat_refresh_mode','eventee_use_mode'"

cleanup_preserved_options() {
  if [ -n "${PRESERVED_OPTIONS_DIR:-}" ] && [ -d "${PRESERVED_OPTIONS_DIR}" ]; then
    rm -rf "${PRESERVED_OPTIONS_DIR}"
  fi
}

trap cleanup_preserved_options EXIT

preserve_local_options() {
  local wp_path="$1"

  PRESERVED_OPTIONS_DIR="$(mktemp -d "${TMPDIR:-/tmp}/webexpo-db-pull-options.XXXXXX")"
  chmod 700 "${PRESERVED_OPTIONS_DIR}"

  local table_prefix
  table_prefix="$(wp_cli "${wp_path}" config get table_prefix)"

  if [[ ! "${table_prefix}" =~ ^[A-Za-z0-9_]+$ ]]; then
    echo "❌ Unsafe WordPress table prefix: ${table_prefix}"
    return 1
  fi

  PRESERVED_OPTIONS_TABLE="${table_prefix}options"

  mysqldump \
    -u "${DB_USERNAME}" \
    -p"${DB_PASSWORD}" \
    --no-create-info \
    --skip-triggers \
    --skip-lock-tables \
    --no-tablespaces \
    --compact \
    --complete-insert \
    --where="option_name IN (${PRESERVED_OPTIONS_SQL_LIST})" \
    "${DB_DATABASE}" \
    "${PRESERVED_OPTIONS_TABLE}" \
    > "${PRESERVED_OPTIONS_DIR}/options.sql"
}

restore_local_options() {
  local _wp_path="$1"

  if [ -z "${PRESERVED_OPTIONS_DIR:-}" ] || [ ! -d "${PRESERVED_OPTIONS_DIR}" ]; then
    echo "❌ Preserved options directory is missing."
    return 1
  fi

  if [ -z "${PRESERVED_OPTIONS_TABLE:-}" ]; then
    echo "❌ Preserved options table is missing."
    return 1
  fi

  # Delete first so options missing locally stay missing after the live import.
  mysql -u "${DB_USERNAME}" -p"${DB_PASSWORD}" "${DB_DATABASE}" \
    -e "DELETE FROM \`${PRESERVED_OPTIONS_TABLE}\` WHERE option_name IN (${PRESERVED_OPTIONS_SQL_LIST});"

  if [ -s "${PRESERVED_OPTIONS_DIR}/options.sql" ]; then
    mysql -u "${DB_USERNAME}" -p"${DB_PASSWORD}" "${DB_DATABASE}" \
      < "${PRESERVED_OPTIONS_DIR}/options.sql"
  fi
}

# --------------------------------------------------
# Preflight
# --------------------------------------------------
require_command ssh
require_command rsync
require_command mysql
require_command mysqldump
require_command gzip
require_command gunzip
require_command wp
require_command git

if [ -z "${DB_USERNAME:-}" ] || [ -z "${DB_PASSWORD:-}" ] || [ -z "${DB_DATABASE:-}" ]; then
  echo "❌ DB_USERNAME / DB_PASSWORD / DB_DATABASE missing from .env"
  exit 1
fi

# --------------------------------------------------
# Interactive mode
# --------------------------------------------------
print_divider
echo "WebExpo sync_from_live.sh"
print_divider

if prompt_yes_no "Full Process?" "YES"; then
  FULL_PROCESS=true
  SKIP_DOWNLOAD=false
  SYNC_LIVE_MEDIA=true
  SYNC_LOCAL_MEDIA=true
else
  FULL_PROCESS=false

  if prompt_yes_no "Skip Download?" "NO"; then
    SKIP_DOWNLOAD=true
  else
    SKIP_DOWNLOAD=false
  fi

  if prompt_yes_no "Sync LIVE wp-content/uploads to repo?" "YES"; then
    SYNC_LIVE_MEDIA=true
  else
    SYNC_LIVE_MEDIA=false
  fi

  if prompt_yes_no "Sync LOCAL wp-content/uploads from repo?" "YES"; then
    SYNC_LOCAL_MEDIA=true
  else
    SYNC_LOCAL_MEDIA=false
  fi
fi

print_divider
echo "Planned actions:"
echo "  Download + import DB: $([ "$SKIP_DOWNLOAD" = false ] && echo "YES" || echo "NO (use latest local SQL)")"
echo "  Sync LIVE media repo: $([ "$SYNC_LIVE_MEDIA" = true ] && echo "YES" || echo "NO")"
echo "  Sync LOCAL media repo: $([ "$SYNC_LOCAL_MEDIA" = true ] && echo "YES" || echo "NO")"
echo "  Refresh local chat search data: $([ "$CHAT_SEARCH_REFRESH" = true ] && echo "YES" || echo "NO")"
print_divider

# --------------------------------------------------
# Step 1: Export + compress remote SQL
# --------------------------------------------------
if [ "$SKIP_DOWNLOAD" = false ]; then
  echo "📦 Exporting and compressing database on remote server..."
  echo "Next password prompts may be:"
  echo "  1) SSH password for ${REMOTE_USER}@${REMOTE_HOST}"
  echo "  2) MySQL password for remote user ${REMOTE_DB_USER}"
  print_divider

  ssh "${REMOTE_USER}@${REMOTE_HOST}" "
  set -e
  rm -f '${REMOTE_SQL_PATH}' '${REMOTE_SQL_GZ_PATH}'
  
  # Pull DB creds from wp-config.php
  WP_CONFIG='/home/*****/public_html/wp-config.php'
  DB_PASS=\$(grep -oP \"define\( 'DB_PASSWORD', '\\K[^']+\" \"\$WP_CONFIG\")
  
  mysqldump --user='${REMOTE_DB_USER}' --password=\"\$DB_PASS\" '${REMOTE_DB_NAME}' \
    --single-transaction --quick --skip-lock-tables > '${REMOTE_SQL_PATH}'
  
  gzip -1 -f '${REMOTE_SQL_PATH}'
  ls -lh '${REMOTE_SQL_GZ_PATH}'
 "

  print_divider
  echo "⬇️  Downloading compressed database dump..."
  rsync -avz "${REMOTE_USER}@${REMOTE_HOST}:${REMOTE_SQL_GZ_PATH}" "${LOCAL_SQL_DIR}/"

  DOWNLOADED_GZ="${LOCAL_SQL_DIR}/${REMOTE_SQL_BASENAME}.sql.gz"
  DATED_SQL="${LOCAL_SQL_DIR}/webexpo_live_$(date +"%Y-%m-%d_%H-%M-%S").sql"

  if [ ! -f "${DOWNLOADED_GZ}" ]; then
    echo "❌ Downloaded gzip file not found: ${DOWNLOADED_GZ}"
    exit 1
  fi

  print_divider
  echo "🗜️  Decompressing locally..."
  gunzip -c "${DOWNLOADED_GZ}" > "${DATED_SQL}"

  if [ ! -f "${DATED_SQL}" ]; then
    echo "❌ Failed to create local SQL file: ${DATED_SQL}"
    exit 1
  fi

  echo "✅ Local SQL ready: ${DATED_SQL}"
fi

# --------------------------------------------------
# Step 2: Find latest SQL file
# --------------------------------------------------
echo "🔎 Finding most recent local SQL file..."

LATEST_SQL="$(latest_sql_file || true)"

if [ -z "${LATEST_SQL}" ]; then
  echo "❌ No SQL or SQL.GZ file found in ${LOCAL_SQL_DIR}"
  exit 1
fi

# If the newest file is still gzipped, decompress it to a temp dated SQL
if [[ "${LATEST_SQL}" == *.sql.gz ]]; then
  TEMP_SQL="${LOCAL_SQL_DIR}/webexpo_live_$(date +"%Y-%m-%d_%H-%M-%S")_autodecompressed.sql"
  echo "🗜️  Latest file is compressed. Decompressing: ${LATEST_SQL}"
  gunzip -c "${LATEST_SQL}" > "${TEMP_SQL}"
  LATEST_SQL="${TEMP_SQL}"
fi

echo "✅ Using SQL file: ${LATEST_SQL}"

# --------------------------------------------------
# Step 2b: Preserve local environment options
# --------------------------------------------------
print_divider
echo "🔒 Preserving local environment options..."
preserve_local_options "${LOCAL_WP_PATH}"
echo "✅ Local environment options captured."

# --------------------------------------------------
# Step 3: Recreate local DB
# --------------------------------------------------
print_divider
echo "🧨 Recreating local database: ${DB_DATABASE}"
mysql -u "${DB_USERNAME}" -p"${DB_PASSWORD}" -e "DROP DATABASE IF EXISTS \`${DB_DATABASE}\`; CREATE DATABASE \`${DB_DATABASE}\`;"

# --------------------------------------------------
# Step 4: Import DB
# --------------------------------------------------
print_divider
echo "📥 Importing SQL into local database..."
mysql -u "${DB_USERNAME}" -p"${DB_PASSWORD}" "${DB_DATABASE}" < "${LATEST_SQL}"

# --------------------------------------------------
# Step 5: WP search-replace
# --------------------------------------------------
print_divider
echo "🔁 Running WP-CLI search-replace..."
cd "${LOCAL_WP_PATH}" || {
  echo "❌ Failed to change directory to ${LOCAL_WP_PATH}"
  exit 1
}

SEARCH_REPLACE_OK=true
if ! wp_cli "${LOCAL_WP_PATH}" search-replace "${REMOTE_URL}" "${LOCAL_URL}" --skip-columns=guid; then
  SEARCH_REPLACE_OK=false
  echo "❌ WP search-replace failed. Restoring preserved local options before exiting..."
fi

print_divider
echo "♻️  Restoring local environment options..."
restore_local_options "${LOCAL_WP_PATH}"
echo "✅ Local environment options restored."

if [ "${SEARCH_REPLACE_OK}" = false ]; then
  exit 1
fi

# --------------------------------------------------
# Step 6: Disable local-only plugins
# --------------------------------------------------
print_divider
echo "🔌 Disabling plugins not needed on local..."
wp_cli "${LOCAL_WP_PATH}" plugin deactivate w3-total-cache matomo advanced-google-recaptcha || true

# --------------------------------------------------
# Step 7: Refresh local chat search data
# --------------------------------------------------
CHAT_SEARCH_REFRESH_STATUS="skipped"
if [ "${CHAT_SEARCH_REFRESH}" = true ]; then
  print_divider
  echo "🔎 Refreshing local chat search data..."
  if wp_cli "${LOCAL_WP_PATH}" webexpo-chat refresh-search-data --wait=600; then
    CHAT_SEARCH_REFRESH_STATUS="succeeded"
    echo "✅ Local chat search data refresh complete."
  else
    CHAT_SEARCH_REFRESH_STATUS="failed"
    echo "⚠️  Local chat search data refresh failed. The database pull is complete, but chat search may remain paused until the content service refresh succeeds."
  fi
else
  echo "⏭️  Skipping local chat search data refresh."
fi

# --------------------------------------------------
# Step 8: Sync LIVE uploads repo
# --------------------------------------------------
if [ "${SYNC_LIVE_MEDIA}" = true ]; then
  print_divider
  echo "🚀 Syncing LIVE wp-content/uploads repo..."
  echo "Next password prompts may be:"
  echo "  1) SSH password for ${REMOTE_USER}@${REMOTE_HOST}"
  echo "  2) Git credentials on remote, if not already configured"
  print_divider

  REMOTE_COMMIT_MSG="updated images for $(date +"%Y-%m-%d %H:%M:%S")"

  ssh "${REMOTE_USER}@${REMOTE_HOST}" "
    set -e
    cd '${REMOTE_UPLOADS_PATH}'
    git add -A
    if git diff --cached --quiet; then
      echo 'No remote media changes to commit.'
    else
      git commit -m '${REMOTE_COMMIT_MSG}'
      git push
    fi
  "

  echo "✅ LIVE media repo sync complete."
fi

# --------------------------------------------------
# Step 9: Sync LOCAL uploads repo
# --------------------------------------------------
if [ "${SYNC_LOCAL_MEDIA}" = true ]; then
  print_divider
  echo "📦 Syncing LOCAL wp-content/uploads repo..."
  cd "${LOCAL_UPLOADS_PATH}" || {
    echo "❌ Failed to change directory to ${LOCAL_UPLOADS_PATH}"
    exit 1
  }

  git fetch origin
  git reset --hard origin/main
  git clean -fd

  echo "✅ LOCAL media repo sync complete."
fi

# --------------------------------------------------
# Done
# --------------------------------------------------
print_divider
echo "✅ Sync complete."
echo
echo "Summary:"
echo "  Local DB imported from: ${LATEST_SQL}"
echo "  Local site path: ${LOCAL_WP_PATH}"
echo "  Local uploads path: ${LOCAL_UPLOADS_PATH}"
echo "  Chat search refresh: ${CHAT_SEARCH_REFRESH_STATUS}"
print_divider


# Sync up data from live site:


# Sync up files from live site:
# ssh *****@*****
# cd /home/*****/public_html/wp-content/uplodas/
# git add . && git commit -m "Jan 2026 update" && git push

# Local:
# cd $HOME/Sites/webexpo/public/wp-content/uploads
# git 
