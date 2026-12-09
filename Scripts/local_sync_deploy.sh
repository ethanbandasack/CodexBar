#!/usr/bin/env bash
# Safely sync this CodexBar fork onto the latest upstream release tag (or
# upstream/main with --track-main), deploy a matching prebuilt arm64 bundle
# from origin's GitHub Release when available (falling back to a local arm64
# release build), verify integrity, atomically deploy to /Applications,
# restart CodexBar, and optionally push the rebased main branch to origin.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STAGED_APP="${ROOT_DIR}/CodexBar.app"
TARGET_APP="/Applications/CodexBar.app"
TARGET_PROCESS_PATTERN="${TARGET_APP}/Contents/MacOS/CodexBar"
CLI_SYMLINK="/opt/homebrew/bin/codexbar"
LOCK_DIR="${TMPDIR:-/tmp}/codexbar-local-sync-deploy.lock"
LOCK_PID_FILE="${LOCK_DIR}/pid"
RELEASE_TAG="fork-latest"

IF_CHANGED=0
SKIP_SYNC=0
NO_PUSH=0
ALLOW_NON_MAIN=0
TRACK_MAIN=0
LOCAL_BUILD=0
NOTIFY=0
INSTALL_STAGE=""
ARTIFACT_TMPDIR=""

log()  { printf '[codexbar-deploy] %s\n' "$*"; }
warn() { printf '[codexbar-deploy] WARN: %s\n' "$*" >&2; }

notify() {
  local title="$1"
  local body="$2"
  if [[ "${NOTIFY}" != "1" ]]; then
    return 0
  fi
  if command -v osascript >/dev/null 2>&1; then
    osascript -e "display notification \"${body//\"/\\\"}\" with title \"${title//\"/\\\"}\"" >/dev/null 2>&1 || true
  fi
}

fail() {
  local msg="$*"
  printf '[codexbar-deploy] ERROR: %s\n' "${msg}" >&2
  notify "CodexBar Sync Failed" "${msg}"
  exit 1
}

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Options:
  --if-changed       Skip build/deploy if /Applications/CodexBar.app already matches HEAD and is running
  --skip-sync        Skip fetching upstream and rebasing
  --track-main       Rebase onto upstream/main instead of the latest stable upstream v* release tag
  --local-build      Always build locally instead of downloading a matching CI release artifact
  --no-push          Skip pushing rebased main to origin with --force-with-lease
  --allow-non-main   Allow running from a branch other than main (skips pushing to origin)
  --notify           Send macOS notifications on update or failure
  -h, --help         Show this help
EOF
}

for arg in "$@"; do
  case "${arg}" in
    --if-changed) IF_CHANGED=1 ;;
    --skip-sync) SKIP_SYNC=1 ;;
    --track-main) TRACK_MAIN=1 ;;
    --local-build) LOCAL_BUILD=1 ;;
    --no-push) NO_PUSH=1 ;;
    --allow-non-main) ALLOW_NON_MAIN=1 ;;
    --notify) NOTIFY=1 ;;
    -h|--help) usage; exit 0 ;;
    *) fail "Unknown option: ${arg}" ;;
  esac
done

cleanup() {
  if [[ -n "${INSTALL_STAGE}" && -e "${INSTALL_STAGE}" ]]; then
    rm -rf "${INSTALL_STAGE}" 2>/dev/null || true
  fi
  if [[ -n "${ARTIFACT_TMPDIR}" && -d "${ARTIFACT_TMPDIR}" ]]; then
    rm -rf "${ARTIFACT_TMPDIR}" 2>/dev/null || true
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

ensure_strings_merge_driver() {
  local driver_script="${ROOT_DIR}/Scripts/merge_strings_driver.py"
  if [[ ! -f "${driver_script}" ]]; then
    return 0
  fi

  git -C "${ROOT_DIR}" config --local merge.strings-kv.name "Key-based .strings merge driver"
  git -C "${ROOT_DIR}" config --local merge.strings-kv.driver "python3 Scripts/merge_strings_driver.py %O %A %B"

  local git_dir attrs_file
  git_dir="$(git -C "${ROOT_DIR}" rev-parse --git-dir)"
  attrs_file="${ROOT_DIR}/${git_dir}/info/attributes"
  mkdir -p "$(dirname "${attrs_file}")"
  if [[ ! -f "${attrs_file}" ]] || ! grep -qxF '*.strings merge=strings-kv' "${attrs_file}"; then
    printf '*.strings merge=strings-kv\n' >> "${attrs_file}"
  fi
}

latest_stable_upstream_tag() {
  git -C "${ROOT_DIR}" tag -l 'v[0-9]*.[0-9]*.[0-9]*' --sort=-v:refname \
    | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' \
    | head -n 1 || true
}

sync_with_upstream() {
  if ! git -C "${ROOT_DIR}" remote get-url upstream >/dev/null 2>&1; then
    fail "Git remote 'upstream' is not configured. Leaving ${TARGET_APP} untouched."
  fi

  ensure_strings_merge_driver

  if git -C "${ROOT_DIR}" remote get-url origin >/dev/null 2>&1; then
    git -C "${ROOT_DIR}" fetch origin main >/dev/null 2>&1 || true
  fi

  local target_ref=""
  local target_label=""

  if [[ "${TRACK_MAIN}" == "1" ]]; then
    log "Fetching upstream/main..."
    if ! git -C "${ROOT_DIR}" fetch upstream main; then
      fail "Failed to fetch upstream/main. Leaving ${TARGET_APP} untouched."
    fi
    target_ref="upstream/main"
    target_label="upstream/main"
  else
    log "Fetching upstream release tags..."
    if ! git -C "${ROOT_DIR}" fetch --tags upstream; then
      fail "Failed to fetch upstream tags. Leaving ${TARGET_APP} untouched."
    fi
    local latest_tag
    latest_tag="$(latest_stable_upstream_tag)"
    if [[ -z "${latest_tag}" ]]; then
      fail "No stable upstream v*.*.* tags found. Leaving ${TARGET_APP} untouched."
    fi
    target_ref="${latest_tag}^{commit}"
    target_label="${latest_tag}"
  fi

  # If CI already rebased origin/main onto target_ref and local main has no unique commits, adopt origin/main.
  if [[ "${CURRENT_BRANCH}" == "main" ]] \
    && git -C "${ROOT_DIR}" rev-parse --verify origin/main >/dev/null 2>&1 \
    && git -C "${ROOT_DIR}" merge-base --is-ancestor "${target_ref}" origin/main; then
    local head_sha origin_sha unapplied
    head_sha="$(git -C "${ROOT_DIR}" rev-parse HEAD)"
    origin_sha="$(git -C "${ROOT_DIR}" rev-parse origin/main)"
    if [[ "${head_sha}" != "${origin_sha}" ]]; then
      unapplied="$(git -C "${ROOT_DIR}" cherry origin/main HEAD | grep '^+' || true)"
      if [[ -z "${unapplied}" ]]; then
        log "Adopting origin/main (already synced with ${target_label})..."
        git -C "${ROOT_DIR}" reset --hard origin/main
        return 0
      fi
    fi
  fi

  if git -C "${ROOT_DIR}" merge-base --is-ancestor "${target_ref}" HEAD; then
    log "Branch ${CURRENT_BRANCH} already contains ${target_label}; no rebase needed."
    return 0
  fi

  log "Rebasing ${CURRENT_BRANCH} onto ${target_label}..."
  if ! git -C "${ROOT_DIR}" rebase "${target_ref}"; then
    warn "Rebase conflict detected; aborting rebase so working tree stays clean."
    git -C "${ROOT_DIR}" rebase --abort || true
    fail "Rebase onto ${target_label} failed. Resolve conflicts manually; ${TARGET_APP} was not modified."
  fi
}

origin_repo_slug() {
  local url
  url="$(git -C "${ROOT_DIR}" remote get-url origin 2>/dev/null || true)"
  if [[ "${url}" =~ github\.com[:/]([^/]+/[^/.]+)(\.git)?$ ]]; then
    printf '%s\n' "${BASH_REMATCH[1]}"
  fi
}

try_download_ci_bundle() {
  local head_sha="$1"
  if [[ "${LOCAL_BUILD}" == "1" ]]; then
    return 1
  fi

  local slug
  slug="$(origin_repo_slug)"
  if [[ -z "${slug}" ]]; then
    return 1
  fi

  local api_url="https://api.github.com/repos/${slug}/releases/tags/${RELEASE_TAG}"
  local release_json=""
  release_json="$(curl -fsSL -H "Accept: application/vnd.github+json" "${api_url}" 2>/dev/null || true)"
  if [[ -z "${release_json}" ]]; then
    return 1
  fi

  local urls
  urls="$(python3 -c '
import json, sys
data = json.load(sys.stdin)
assets = {a["name"]: a["browser_download_url"] for a in data.get("assets", [])}
meta = assets.get("metadata.json", "")
zip_url = assets.get("CodexBar-arm64.zip", "")
if meta and zip_url:
    print(meta)
    print(zip_url)
' <<< "${release_json}" 2>/dev/null || true)"

  local meta_url zip_url
  meta_url="$(printf '%s\n' "${urls}" | sed -n '1p')"
  zip_url="$(printf '%s\n' "${urls}" | sed -n '2p')"
  if [[ -z "${meta_url}" || -z "${zip_url}" ]]; then
    return 1
  fi

  ARTIFACT_TMPDIR="$(mktemp -d "${TMPDIR:-/tmp}/codexbar-ci-bundle.XXXXXX")"
  local meta_file="${ARTIFACT_TMPDIR}/metadata.json"
  local zip_file="${ARTIFACT_TMPDIR}/CodexBar-arm64.zip"

  if ! curl -fsSL "${meta_url}" -o "${meta_file}" 2>/dev/null; then
    return 1
  fi

  local meta_commit meta_sha256
  meta_commit="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("commit",""))' "${meta_file}" 2>/dev/null || true)"
  meta_sha256="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("sha256",""))' "${meta_file}" 2>/dev/null || true)"

  if [[ "${meta_commit}" != "${head_sha}" ]]; then
    log "CI release ${RELEASE_TAG} is for ${meta_commit:0:9} (need ${head_sha:0:9}); falling back to local build."
    return 1
  fi

  log "Downloading prebuilt arm64 bundle from ${slug} (${RELEASE_TAG}, ${head_sha:0:9})..."
  if ! curl -fsSL "${zip_url}" -o "${zip_file}"; then
    warn "Failed to download CI bundle; falling back to local build."
    return 1
  fi

  if [[ -n "${meta_sha256}" ]]; then
    local actual_sha256
    actual_sha256="$(shasum -a 256 "${zip_file}" | awk '{print $1}')"
    if [[ "${actual_sha256}" != "${meta_sha256}" ]]; then
      warn "CI bundle SHA-256 mismatch (expected ${meta_sha256}, got ${actual_sha256}); falling back to local build."
      return 1
    fi
  fi

  local extract_dir="${ARTIFACT_TMPDIR}/extracted"
  mkdir -p "${extract_dir}"
  ditto -xk "${zip_file}" "${extract_dir}"

  if [[ ! -d "${extract_dir}/CodexBar.app" ]]; then
    warn "Downloaded archive did not contain CodexBar.app; falling back to local build."
    return 1
  fi

  codesign --verify --deep --strict "${extract_dir}/CodexBar.app" || {
    warn "Downloaded bundle failed codesign verification; falling back to local build."
    return 1
  }

  rm -rf "${STAGED_APP}"
  ditto "${extract_dir}/CodexBar.app" "${STAGED_APP}"
  log "Verified prebuilt CI bundle (${head_sha:0:9})."
  return 0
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
  local push_cmd=(git -C "${ROOT_DIR}")
  if command -v gh >/dev/null 2>&1; then
    push_cmd+=(-c credential.helper= -c "credential.helper=!$(command -v gh) auth git-credential")
  fi
  if ! GIT_TERMINAL_PROMPT=0 "${push_cmd[@]}" push --force-with-lease origin main; then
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

installed_short_version() {
  local plist="${TARGET_APP}/Contents/Info.plist"
  if [[ ! -f "${plist}" ]]; then
    return 0
  fi
  /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "${plist}" 2>/dev/null || true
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

ensure_cli_symlink() {
  local cli_bin="${TARGET_APP}/Contents/Helpers/CodexBarCLI"
  if [[ -x "${cli_bin}" && -w "$(dirname "${CLI_SYMLINK}")" ]]; then
    ln -sfn "${cli_bin}" "${CLI_SYMLINK}"
  fi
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
  ensure_cli_symlink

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

  local pid version short_sha
  pid="$(pgrep -f "${TARGET_PROCESS_PATTERN}" | head -n 1)"
  version="$(installed_short_version)"
  short_sha="$(git -C "${ROOT_DIR}" rev-parse --short HEAD)"
  log "Deployed and running (pid ${pid}, v${version:-unknown}, commit ${short_sha})."
  notify "CodexBar Updated" "v${version:-unknown} (${short_sha}) deployed and running."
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

HEAD_SHA="$(git rev-parse HEAD)"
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

if ! try_download_ci_bundle "${HEAD_SHA}"; then
  log "Building and packaging arm64 release bundle (${HEAD_SHORT})..."
  ARCHES="arm64" CODEXBAR_SIGNING="adhoc" "${ROOT_DIR}/Scripts/package_app.sh" release

  if [[ ! -d "${STAGED_APP}" ]]; then
    fail "Expected staged bundle at ${STAGED_APP} was not created."
  fi
  codesign --verify --deep --strict "${STAGED_APP}"
fi

deploy_staged_app
push_origin_if_possible
