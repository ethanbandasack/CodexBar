#!/usr/bin/env bash
# Safely rebase this CodexBar fork onto upstream/main, build and package an
# arm64 release bundle, verify integrity, atomically deploy to /Applications,
# restart CodexBar, and optionally push the rebased main branch to origin.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STAGED_APP="${ROOT_DIR}/CodexBar.app"
TARGET_APP="/Applications/CodexBar.app"
TARGET_PROCESS_PATTERN="${TARGET_APP}/Contents/MacOS/CodexBar"
LOCK_DIR="${TMPDIR:-/tmp}/codexbar-local-sync-deploy.lock"
LOCK_PID_FILE="${LOCK_DIR}/pid"

IF_CHANGED=0
SKIP_SYNC=0
NO_PUSH=0
ALLOW_NON_MAIN=0
INSTALL_STAGE=""

log()  { printf '[codexbar-deploy] %s\n' "$*"; }
warn() { printf '[codexbar-deploy] WARN: %s\n' "$*" >&2; }
fail() { printf '[codexbar-deploy] ERROR: %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Options:
  --if-changed       Skip build/deploy if /Applications/CodexBar.app already matches HEAD and is running
  --skip-sync        Skip git fetch upstream and git rebase upstream/main
  --no-push          Skip pushing rebased main to origin with --force-with-lease
  --allow-non-main   Allow running from a branch other than main (skips pushing to origin)
  -h, --help         Show this help
EOF
}

for arg in "$@"; do
  case "${arg}" in
    --if-changed) IF_CHANGED=1 ;;
    --skip-sync) SKIP_SYNC=1 ;;
    --no-push) NO_PUSH=1 ;;
    --allow-non-main) ALLOW_NON_MAIN=1 ;;
    -h|--help) usage; exit 0 ;;
    *) fail "Unknown option: ${arg}" ;;
  esac
done

cleanup() {
  if [[ -n "${INSTALL_STAGE}" && -e "${INSTALL_STAGE}" ]]; then
    rm -rf "${INSTALL_STAGE}" 2>/dev/null || true
  fi
  if [[ -d "${LOCK_DIR}" ]]; then
    local lock_pid=""
    lock_pid="$(cat "${LOCK_PID_FILE}" 2>/dev/null || true)"
    if [[ "${lock_pid}" == "$$" ]]; then
      rm -rf "${LOCK_DIR}" 2>/dev/null || true
    fi
  fi
}
trap cleanup EXIT INT TERM

acquire_lock() {
  if mkdir "${LOCK_DIR}" 2>/dev/null; then
    printf '%s\n' "$$" > "${LOCK_PID_FILE}"
    return 0
  fi

  local existing_pid=""
  existing_pid="$(cat "${LOCK_PID_FILE}" 2>/dev/null || true)"
  if [[ -n "${existing_pid}" ]] && kill -0 "${existing_pid}" 2>/dev/null; then
    warn "Another deploy is already running (pid ${existing_pid}); skipping."
    exit 0
  fi

  rm -rf "${LOCK_DIR}"
  mkdir "${LOCK_DIR}"
  printf '%s\n' "$$" > "${LOCK_PID_FILE}"
}

ensure_clean_repo() {
  local git_dir
  git_dir="$(git -C "${ROOT_DIR}" rev-parse --git-dir)"
  if [[ -d "${ROOT_DIR}/${git_dir}/rebase-merge" || -d "${ROOT_DIR}/${git_dir}/rebase-apply" || -f "${ROOT_DIR}/${git_dir}/MERGE_HEAD" ]]; then
    fail "A git rebase or merge is already in progress in ${ROOT_DIR}. Leaving ${TARGET_APP} untouched."
  fi

  if [[ -n "$(git -C "${ROOT_DIR}" status --porcelain)" ]]; then
    fail "Working tree is dirty in ${ROOT_DIR}. Commit or stash changes first; leaving ${TARGET_APP} untouched."
  fi
}

sync_with_upstream() {
  if ! git -C "${ROOT_DIR}" remote get-url upstream >/dev/null 2>&1; then
    fail "Git remote 'upstream' is not configured. Leaving ${TARGET_APP} untouched."
  fi

  log "Fetching upstream/main..."
  if ! git -C "${ROOT_DIR}" fetch upstream main; then
    fail "Failed to fetch upstream/main. Leaving ${TARGET_APP} untouched."
  fi

  log "Rebasing ${CURRENT_BRANCH} onto upstream/main..."
  if ! git -C "${ROOT_DIR}" rebase upstream/main; then
    warn "Rebase conflict detected; aborting rebase so working tree stays clean."
    git -C "${ROOT_DIR}" rebase --abort || true
    fail "Rebase onto upstream/main failed. Resolve conflicts manually; ${TARGET_APP} was not modified."
  fi
}

push_origin_if_possible() {
  if [[ "${NO_PUSH}" == "1" || "${CURRENT_BRANCH}" != "main" ]]; then
    return 0
  fi
  if ! git -C "${ROOT_DIR}" remote get-url origin >/dev/null 2>&1; then
    return 0
  fi

  local local_sha origin_sha
  local_sha="$(git -C "${ROOT_DIR}" rev-parse HEAD)"
  origin_sha="$(git -C "${ROOT_DIR}" rev-parse origin/main 2>/dev/null || true)"
  if [[ "${local_sha}" == "${origin_sha}" ]]; then
    return 0
  fi

  log "Pushing rebased main to origin (--force-with-lease)..."
  if ! git -C "${ROOT_DIR}" push --force-with-lease origin main; then
    warn "Could not push main to origin (offline or rejected); local deploy remains intact."
  fi
}

installed_git_commit() {
  local plist="${TARGET_APP}/Contents/Info.plist"
  if [[ ! -f "${plist}" ]]; then
    return 0
  fi
  /usr/libexec/PlistBuddy -c "Print :CodexGitCommit" "${plist}" 2>/dev/null || true
}

stop_running_codexbar() {
  is_running() {
    pgrep -f "CodexBar.app/Contents/MacOS/CodexBar" >/dev/null 2>&1 \
      || pgrep -x "CodexBar" >/dev/null 2>&1
  }

  for _ in {1..25}; do
    pkill -f "CodexBar.app/Contents/MacOS/CodexBar" 2>/dev/null || true
    pkill -x "CodexBar" 2>/dev/null || true
    if ! is_running; then
      break
    fi
    sleep 0.2
  done

  if is_running; then
    pkill -9 -f "CodexBar.app/Contents/MacOS/CodexBar" 2>/dev/null || true
    pkill -9 -x "CodexBar" 2>/dev/null || true
    for _ in {1..15}; do
      is_running || break
      sleep 0.2
    done
  fi

  pkill -f "claude (/status|/usage) --allowed-tools" 2>/dev/null || true
}

deploy_staged_app() {
  local backup_app="/Applications/.CodexBar.app.backup.$$"
  INSTALL_STAGE="/Applications/.CodexBar.app.staging.$$"

  rm -rf "${INSTALL_STAGE}" "${backup_app}"
  log "Staging verified bundle into /Applications..."
  ditto "${STAGED_APP}" "${INSTALL_STAGE}"
  codesign --verify --deep --strict "${INSTALL_STAGE}"

  log "Stopping running CodexBar instance..."
  stop_running_codexbar

  log "Atomically replacing ${TARGET_APP}..."
  if [[ -d "${TARGET_APP}" ]]; then
    mv "${TARGET_APP}" "${backup_app}"
  fi

  if ! mv "${INSTALL_STAGE}" "${TARGET_APP}"; then
    if [[ -d "${backup_app}" ]]; then
      mv "${backup_app}" "${TARGET_APP}" || true
    fi
    fail "Failed to replace ${TARGET_APP}; restored previous bundle."
  fi
  INSTALL_STAGE=""
  rm -rf "${backup_app}" 2>/dev/null || true

  log "Launching ${TARGET_APP}..."
  open -n "${TARGET_APP}"

  local started=0
  for _ in {1..15}; do
    if pgrep -f "${TARGET_PROCESS_PATTERN}" >/dev/null 2>&1; then
      started=1
      break
    fi
    sleep 0.4
  done
  if [[ "${started}" != "1" ]]; then
    fail "CodexBar did not appear after launch. Check Console.app crash reports."
  fi

  sleep 1
  if ! pgrep -f "${TARGET_PROCESS_PATTERN}" >/dev/null 2>&1; then
    fail "CodexBar exited immediately after launch. Check Console.app crash reports."
  fi

  local pid
  pid="$(pgrep -f "${TARGET_PROCESS_PATTERN}" | head -n 1)"
  log "Deployed and running (pid ${pid}, commit $(git -C "${ROOT_DIR}" rev-parse --short HEAD))."
}

acquire_lock
cd "${ROOT_DIR}"
ensure_clean_repo

CURRENT_BRANCH="$(git symbolic-ref --short HEAD 2>/dev/null || true)"
if [[ -z "${CURRENT_BRANCH}" ]]; then
  fail "HEAD is detached. Checkout main before deploying; leaving ${TARGET_APP} untouched."
fi
if [[ "${CURRENT_BRANCH}" != "main" && "${ALLOW_NON_MAIN}" != "1" ]]; then
  fail "Current branch is '${CURRENT_BRANCH}' (expected 'main'). Leaving ${TARGET_APP} untouched."
fi

if [[ "${SKIP_SYNC}" != "1" ]]; then
  sync_with_upstream
fi

HEAD_SHORT="$(git rev-parse --short HEAD)"
if [[ "${IF_CHANGED}" == "1" ]]; then
  INSTALLED_COMMIT="$(installed_git_commit)"
  if [[ -n "${INSTALLED_COMMIT}" && "${INSTALLED_COMMIT}" == "${HEAD_SHORT}" ]] \
    && pgrep -f "${TARGET_PROCESS_PATTERN}" >/dev/null 2>&1; then
    log "Already up to date at ${HEAD_SHORT} and running; skipping rebuild."
    push_origin_if_possible
    exit 0
  fi
fi

log "Building and packaging arm64 release bundle (${HEAD_SHORT})..."
ARCHES="arm64" CODEXBAR_SIGNING="adhoc" "${ROOT_DIR}/Scripts/package_app.sh" release

if [[ ! -d "${STAGED_APP}" ]]; then
  fail "Expected staged bundle at ${STAGED_APP} was not created."
fi
codesign --verify --deep --strict "${STAGED_APP}"

deploy_staged_app
push_origin_if_possible
