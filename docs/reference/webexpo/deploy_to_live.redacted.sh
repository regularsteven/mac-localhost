#!/bin/bash
# Usage: ./deploy_to_live.sh
# Run from $HOME/Sites/webexpo
#
# Deploys the most recently built theme zip to the live server.
# Requires the zip to have been built first via:
#   cd public_html/wp-content/themes/webexpo-theme && npm run build:zip
#
# Deploy flow:
#   1. Detect the most recent webexpo-theme-*.zip locally, confirm with user
#   2. Upload zip to remote home dir
#   3. Unzip to staging folder alongside live theme
#   4. Verify staging contains style.css and functions.php
#   5. Rename live theme to webexpo-theme-restore-{timestamp}
#   6. Rename staging to webexpo-theme (live swap)
#   7. Clean up remote zip

set -euo pipefail

# --------------------------------------------------
# Config
# --------------------------------------------------
REMOTE_USER="*****"
REMOTE_HOST="*****"
REMOTE_HOME="/home/*****"
REMOTE_THEMES="/home/*****/public_html/wp-content/themes"
REMOTE_LIVE="${REMOTE_THEMES}/webexpo-theme"
REMOTE_STAGING="${REMOTE_THEMES}/webexpo-theme-deploy"

LOCAL_THEMES_DIR="$HOME/Sites/webexpo/public_html/wp-content/themes"

# Timestamp generated locally so it's consistent across SSH calls
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
REMOTE_RESTORE="${REMOTE_THEMES}/webexpo-theme-restore-${TIMESTAMP}"

# --------------------------------------------------
# Helpers
# --------------------------------------------------
print_divider() {
  echo "--------------------------------------------------"
}

fail() {
  echo "❌ $1"
  exit 1
}

ask_yes_no() {
  local prompt="$1"
  local default="${2:-N}"
  local answer

  read -r -p "$prompt [y/N]: " answer
  answer=${answer:-$default}
  answer=$(echo "${answer}" | tr '[:lower:]' '[:upper:]')

  [ "${answer}" = "Y" ] || [ "${answer}" = "YES" ]
}

# --------------------------------------------------
# Step 0: Detect latest zip
# --------------------------------------------------
print_divider
echo "WebExpo deploy_to_live.sh"
print_divider

LOCAL_ZIP=$(ls -t "${LOCAL_THEMES_DIR}"/webexpo-theme-*.zip 2>/dev/null | head -n 1 || true)

if [ -z "${LOCAL_ZIP}" ]; then
  fail "No webexpo-theme-*.zip found in ${LOCAL_THEMES_DIR}. Run 'npm run build:zip' first."
fi

ZIP_FILENAME=$(basename "${LOCAL_ZIP}")

echo "Zip to deploy: ${ZIP_FILENAME}"
echo ""
read -r -p "Proceed with deploy? [yes/NO]: " CONFIRM
CONFIRM=$(echo "${CONFIRM}" | tr '[:lower:]' '[:upper:]')

if [ "${CONFIRM}" != "YES" ] && [ "${CONFIRM}" != "Y" ]; then
  echo "Aborted."
  exit 0
fi

print_divider
REMOTE_ZIP="${REMOTE_HOME}/${ZIP_FILENAME}"

# --------------------------------------------------
# Step 1: Upload zip
# --------------------------------------------------
echo "📤 Uploading ${ZIP_FILENAME} to ${REMOTE_USER}@${REMOTE_HOST}:${REMOTE_HOME}/"
scp "${LOCAL_ZIP}" "${REMOTE_USER}@${REMOTE_HOST}:${REMOTE_ZIP}" \
  || fail "Upload failed."
echo "✅ Upload complete."

# --------------------------------------------------
# Step 2: Unzip to staging folder
# --------------------------------------------------
print_divider
echo "📦 Extracting to staging folder: ${REMOTE_STAGING}"
ssh "${REMOTE_USER}@${REMOTE_HOST}" "
  set -e
  rm -rf '${REMOTE_STAGING}'
  rm -rf /tmp/webexpo-stage
  unzip -q '${REMOTE_ZIP}' -d /tmp/webexpo-stage
  mv /tmp/webexpo-stage/webexpo-theme '${REMOTE_STAGING}'
  rm -rf /tmp/webexpo-stage
" || fail "Failed to extract zip or move staging folder. Deploy aborted."
echo "✅ Extraction complete."

# --------------------------------------------------
# Step 3: Verify staging structure
# --------------------------------------------------
print_divider
echo "🔍 Verifying staging structure..."
ssh "${REMOTE_USER}@${REMOTE_HOST}" "
  test -f '${REMOTE_STAGING}/style.css'     || { echo 'MISSING: style.css';     exit 1; }
  test -f '${REMOTE_STAGING}/functions.php' || { echo 'MISSING: functions.php'; exit 1; }
  test -f '${REMOTE_STAGING}/checkin-relay/Dockerfile' || { echo 'MISSING: checkin-relay/Dockerfile'; exit 1; }
  test -f '${REMOTE_STAGING}/checkin-relay/docker-compose.yml' || { echo 'MISSING: checkin-relay/docker-compose.yml'; exit 1; }
  test -f '${REMOTE_STAGING}/checkin-relay/package.json' || { echo 'MISSING: checkin-relay/package.json'; exit 1; }
  test -f '${REMOTE_STAGING}/checkin-relay/package-lock.json' || { echo 'MISSING: checkin-relay/package-lock.json'; exit 1; }
  test -f '${REMOTE_STAGING}/checkin-relay/src/server.js' || { echo 'MISSING: checkin-relay/src/server.js'; exit 1; }
  test -f '${REMOTE_STAGING}/checkin-relay/deploy_from_theme.sh' || { echo 'MISSING: checkin-relay/deploy_from_theme.sh'; exit 1; }
" || fail "Staging folder failed verification. Deploy aborted — live site untouched."
echo "✅ style.css, functions.php, and check-in relay package confirmed."

# --------------------------------------------------
# Step 4: Atomic swap
# --------------------------------------------------
print_divider
echo "Staging folder is ready and verified."
echo ""
echo "This is your last chance to inspect before the live swap."
echo "To check manually, open a new terminal and run:"
echo "  ssh ${REMOTE_USER}@${REMOTE_HOST}"
echo "  ls ${REMOTE_THEMES}/"
echo ""
read -r -p "Proceed with live swap? [yes/NO]: " SWAP_CONFIRM
SWAP_CONFIRM=$(echo "${SWAP_CONFIRM}" | tr '[:lower:]' '[:upper:]')

if [ "${SWAP_CONFIRM}" != "YES" ] && [ "${SWAP_CONFIRM}" != "Y" ]; then
  echo ""
  echo "Swap aborted. Staging folder left in place at:"
  echo "  ${REMOTE_STAGING}"
  echo "Clean it up when ready: ssh ${REMOTE_USER}@${REMOTE_HOST} \"rm -rf '${REMOTE_STAGING}'\""
  exit 0
fi

print_divider
echo "🔄 Swapping themes..."
ssh "${REMOTE_USER}@${REMOTE_HOST}" "
  set -e
  mv '${REMOTE_LIVE}' '${REMOTE_RESTORE}'
  mv '${REMOTE_STAGING}' '${REMOTE_LIVE}'
" || fail "Swap failed. Check remote manually — staging may still be at ${REMOTE_STAGING}."
echo "✅ Swap complete. Restore point: webexpo-theme-restore-${TIMESTAMP}"

# --------------------------------------------------
# Step 5: Optional relay deploy
# --------------------------------------------------
print_divider
if ask_yes_no "Deploy/restart check-in relay?" "N"; then
  echo "🚀 Deploying check-in relay..."
  ssh -tt "${REMOTE_USER}@${REMOTE_HOST}" "bash '${REMOTE_LIVE}/checkin-relay/deploy_from_theme.sh'" \
    || fail "Relay deploy failed. Theme swap completed; inspect relay status before retrying."
  echo "✅ Relay deploy complete."
else
  echo "Relay deploy skipped. Existing relay container left untouched."
fi

# --------------------------------------------------
# Step 6: Cleanup
# --------------------------------------------------
print_divider
echo "🧹 Cleaning up remote zip..."
ssh "${REMOTE_USER}@${REMOTE_HOST}" "rm -f '${REMOTE_ZIP}'" \
  || echo "⚠️  Could not remove remote zip (non-fatal): ${REMOTE_ZIP}"

# --------------------------------------------------
# Done
# --------------------------------------------------
print_divider
echo "✅ Deploy complete."
echo ""
echo "  Deployed:      ${ZIP_FILENAME}"
echo "  Restore point: webexpo-theme-restore-${TIMESTAMP}"
echo ""
echo "Verify at: https://*****/wp-admin/themes.php"
print_divider
