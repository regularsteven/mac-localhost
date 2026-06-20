#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG_FILE="$ROOT_DIR/config/sites.env"
CONFIG_EXAMPLE="$ROOT_DIR/config/sites.example.env"
SITES_FILE="$ROOT_DIR/config/sites.tsv"

log() {
  printf '%s\n' "$*"
}

warn() {
  printf 'Warning: %s\n' "$*" >&2
}

fail() {
  printf 'Error: %s\n' "$*" >&2
  exit 1
}

have() {
  command -v "$1" >/dev/null 2>&1
}

bool_enabled() {
  case "${1:-}" in
    true|TRUE|yes|YES|1) return 0 ;;
    *) return 1 ;;
  esac
}

load_config() {
  if [[ -f "$CONFIG_FILE" ]]; then
    # shellcheck disable=SC1090
    source "$CONFIG_FILE"
  else
    # shellcheck disable=SC1090
    source "$CONFIG_EXAMPLE"
  fi

  SITES_ROOT="${SITES_ROOT:-$HOME/Sites}"
  GIT_PROTOCOL="${GIT_PROTOCOL:-ssh}"
  DB_HOST="${DB_HOST:-127.0.0.1}"
  DB_PORT="${DB_PORT:-3306}"
  DB_ROOT_USER="${DB_ROOT_USER:-root}"
  DB_ROOT_PASSWORD="${DB_ROOT_PASSWORD:-}"
  LOCAL_DB_PASSWORD="${LOCAL_DB_PASSWORD:-}"
  RUN_MIGRATIONS="${RUN_MIGRATIONS:-false}"
  RUN_NPM_INSTALL="${RUN_NPM_INSTALL:-true}"
  RUN_COMPOSER_INSTALL="${RUN_COMPOSER_INSTALL:-true}"
}

ensure_local_config() {
  if [[ -f "$CONFIG_FILE" ]]; then
    return 0
  fi

  local generated_password
  if have openssl; then
    generated_password="$(openssl rand -hex 24 | tr -d '\n')"
  else
    generated_password="change-me-local-db-password"
  fi

  sed "s/^LOCAL_DB_PASSWORD=.*/LOCAL_DB_PASSWORD=\"$generated_password\"/" "$CONFIG_EXAMPLE" > "$CONFIG_FILE"
  chmod 600 "$CONFIG_FILE"
  log "Created ignored local config: $CONFIG_FILE"
}

site_repo_url() {
  local repo_path="$1"
  case "$GIT_PROTOCOL" in
    ssh) printf 'git@github.com:%s.git\n' "$repo_path" ;;
    https) printf 'https://github.com/%s.git\n' "$repo_path" ;;
    *) fail "Unsupported GIT_PROTOCOL '$GIT_PROTOCOL'. Use ssh or https." ;;
  esac
}

read_sites() {
  awk -F '\t' 'NF >= 4 && $1 !~ /^#/ {print $1 "\t" $2 "\t" $3 "\t" $4}' "$SITES_FILE"
}
