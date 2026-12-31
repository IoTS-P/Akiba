#!/bin/bash
# auto_update.sh — background update checker + applier for Akiba.
#
# Three modes:
#   --daemon   Background loop: check GitHub every 3 days, download
#              new artifacts to a staging directory.  Started by the
#              container entrypoint.
#   --check    One-shot check (manual trigger from the Settings API).
#              Downloads artifacts if a newer release exists.
#   --apply    Apply staged artifacts (called by entrypoint on startup
#              before services start).  Swaps daemon/framework/mods
#              in place, preserving ghidra_projects/.
#
# Updates are NEVER applied while services are running — only on the
# next container restart via --apply.  The frontend shows a
# notification when an update is staged and tells the user to restart.

set -euo pipefail

# ---- Configuration ----
GITHUB_REPO="IoTS-P/Akiba"
GITHUB_WEB="https://github.com/${GITHUB_REPO}"
UPDATE_DIR="/home/akiba/.akiba/updates"
STAGING_DIR="$UPDATE_DIR/staging"
STATUS_FILE="$UPDATE_DIR/status.json"
VERSION_FILE="/home/akiba/.akiba/current_version"
CHECK_INTERVAL_SECONDS=$((3 * 24 * 60 * 60))  # 3 days
DOWNLOAD_TIMEOUT=300  # 5 minutes per artifact

# Asset name patterns (regex) — only download what we need.
ASSET_PATTERNS=(
    'akiba_db_daemon-[0-9].*\.zip'
    'akiba-[0-9].*\.zip'
    'amod-AkibaUtils-[0-9].*\.jar'
)

# A build the operator installed by hand is their decision: with either the environment
# variable or the marker file set, neither mode touches the installation. Local builds are
# how this project is developed and tested, and silently replacing them costs a restart to
# notice and another to undo.
DISABLE_FILE="$UPDATE_DIR/disabled"

auto_update_disabled() {
    [ "${AKIBA_AUTO_UPDATE:-1}" = "0" ] || [ -f "$DISABLE_FILE" ]
}

mkdir -p "$UPDATE_DIR" "$STAGING_DIR"

# ---- Helpers ----

log()  { printf '[auto-update] %s\n' "$*"; }
err()  { printf '[auto-update] ERROR: %s\n' "$*" >&2; }

get_current_version() {
    if [ -s "$VERSION_FILE" ]; then
        tr -d '[:space:]' < "$VERSION_FILE"
        return
    fi
    # A volume mounted over ~/.akiba may not contain the image's version marker yet.
    # The installed framework jar still names the version it was built as.
    local jar=""
    jar=$(ls -1 /home/akiba/akiba_framework/lib/akiba_framework-*.jar 2>/dev/null | head -1 || true)
    if [ -n "$jar" ]; then
        local base
        base=$(basename "$jar" .jar)
        printf '%s' "${base#akiba_framework-}"
        return
    fi
    echo "unknown"
}

# Write the status JSON file consumed by the backend API.
# Args: lastCheck currentVersion latestVersion updateAvailable(staged_json) error_json
write_status() {
    local last_check="$1" current="$2" latest="$3" available="$4" staged_json="$5" error_json="$6"
    cat > "$STATUS_FILE" <<EOF
{
  "lastCheck": "$last_check",
  "currentVersion": "$current",
  "latestVersion": "$latest",
  "updateAvailable": $available,
  "stagedArtifacts": $staged_json,
  "error": $error_json
}
EOF
}

# Compare two semver-like strings.  Prints "newer", "older", or "equal".
version_cmp() {
    python3 -c "
import sys
def p(v):
    parts = v.lstrip('v').split('.')
    return tuple(int(x) for x in parts if x.isdigit())
a, b = p(sys.argv[1]), p(sys.argv[2])
print('newer' if a < b else 'older' if a > b else 'equal')
" "$1" "$2" 2>/dev/null || echo "unknown"
}

# Resolve the latest release tag and its assets from the public release pages.
#
# api.github.com allows only 60 unauthenticated requests per hour per shared IP; containers
# behind a NAT/proxy routinely get HTTP 403 before they ever see this script's work. The
# release page redirect (/releases/latest -> /releases/tag/<tag>) and the expanded asset
# fragment are normal github.com HTML and are not subject to that API quota.
fetch_latest_version() {
    local effective=""
    effective=$(curl -fsSL --max-time 30 -o /dev/null -w '%{url_effective}' \
        "${GITHUB_WEB}/releases/latest" 2>/dev/null) || effective=""
    if [[ "$effective" =~ /releases/tag/([^/?#]+)$ ]]; then
        printf '%s\n' "${BASH_REMATCH[1]}"
        return 0
    fi

    # The Atom feed is the fallback when the HTML redirect is unavailable.
    local atom=""
    atom=$(curl -fsS --max-time 30 "${GITHUB_WEB}/releases.atom" 2>/dev/null) || return 1
    printf '%s' "$atom" | python3 -c '
import sys
import xml.etree.ElementTree as ET

root = ET.fromstring(sys.stdin.read())
ns = {"a": "http://www.w3.org/2005/Atom"}
entry = root.find("a:entry", ns)
if entry is not None:
    for link in entry.findall("a:link", ns):
        href = link.get("href", "")
        marker = "/releases/tag/"
        if marker in href:
            print(href.rsplit(marker, 1)[-1])
            break
' 2>/dev/null || return 1
}

fetch_release_assets() {
    local tag="$1"
    local html=""
    html=$(curl -fsS --max-time 30 "${GITHUB_WEB}/releases/expanded_assets/${tag}" 2>/dev/null) || return 1
    printf '%s' "$html" | python3 -c '
import html
import re
import sys

text = sys.stdin.read()
seen = set()
for match in re.finditer(r"href=\"([^\"]*/releases/download/[^\"]+)\"", text):
    path = html.unescape(match.group(1))
    if path in seen:
        continue
    seen.add(path)
    name = path.rsplit("/", 1)[-1]
    url = "https://github.com" + path if path.startswith("/") else path
    print(name + "|" + url)
' 2>/dev/null
}

# Download a release asset robustly.
#
# GitHub redirects release downloads from github.com to release-assets.githubusercontent.com,
# a separate CDN. Some NATs/proxies that allow github.com still reset TLS connections to that
# host (curl 35, "unexpected eof while reading"). Try HTTP/1.1, IPv4/TLS 1.2 variants, then
# wget and python's urllib, which use different TLS stacks/paths; all stages write only to a
# temporary file and publish the destination after a non-empty download.
download_asset() {
    local url="$1" dest="$2"
    local tmp="${dest}.tmp"
    local attempt extra
    rm -f "$tmp"

    for attempt in 1 2 3; do
        extra=()
        if [ "$attempt" -eq 2 ]; then extra+=(--ipv4); fi
        if [ "$attempt" -eq 3 ]; then extra+=(--ipv4 --tlsv1.2); fi
        if curl -fsSL --http1.1 --connect-timeout 20 --max-time "$DOWNLOAD_TIMEOUT" \
            "${extra[@]}" "$url" -o "$tmp" 2>/dev/null; then
            if [ -s "$tmp" ]; then
                mv -f "$tmp" "$dest"
                return 0
            fi
        fi
        rm -f "$tmp"
        if [ "$attempt" -lt 3 ]; then sleep $((attempt * 2)); fi
    done

    if command -v wget >/dev/null 2>&1; then
        if wget -q --timeout=30 --tries=2 -O "$tmp" "$url" 2>/dev/null; then
            if [ -s "$tmp" ]; then
                mv -f "$tmp" "$dest"
                return 0
            fi
        fi
        rm -f "$tmp"
    fi

    if command -v python3 >/dev/null 2>&1; then
        if python3 - "$url" "$tmp" <<'PY'
import shutil
import sys
import urllib.request

url, out = sys.argv[1], sys.argv[2]
try:
    with urllib.request.urlopen(url, timeout=30) as response, open(out, "wb") as dest:
        shutil.copyfileobj(response, dest)
except Exception as exc:
    print(f"python download failed: {exc}", file=sys.stderr)
    sys.exit(1)
PY
        then
            if [ -s "$tmp" ]; then
                mv -f "$tmp" "$dest"
                return 0
            fi
        fi
        rm -f "$tmp"
    fi
    return 1
}

# ---- Core: check GitHub and download ----

do_check() {
    if auto_update_disabled; then
        log "Auto-update disabled; not checking for releases"
        return 0
    fi
    local current_version
    current_version=$(get_current_version)
    local now
    now=$(date -u +%Y-%m-%dT%H:%M:%SZ)

    log "Checking for updates (current: $current_version)..."

    local latest_version
    if ! latest_version=$(fetch_latest_version); then
        err "Failed to resolve latest release"
        write_status "$now" "$current_version" "" false "[]" '"Failed to resolve latest release"'
        return 1
    fi

    if [ -z "$latest_version" ]; then
        err "No release tag found"
        write_status "$now" "$current_version" "" false "[]" '"No release tag found"'
        return 1
    fi

    # Compare versions
    local cmp
    cmp=$(version_cmp "$current_version" "$latest_version")

    if [ "$cmp" != "newer" ]; then
        log "Up to date (current: $current_version, latest: $latest_version)"
        write_status "$now" "$current_version" "$latest_version" false "[]" "null"
        return 0
    fi

    log "New version available: $latest_version (current: $current_version)"

    # Download matching assets to staging
    # Use a temp file to avoid the pipe subshell issue with arrays.
    local assets_tmp
    assets_tmp=$(mktemp)
    if ! fetch_release_assets "$latest_version" > "$assets_tmp"; then
        rm -f "$assets_tmp"
        err "Failed to read release assets for $latest_version"
        write_status "$now" "$current_version" "$latest_version" true "[]" '"Failed to read release assets"'
        return 1
    fi
    if [ ! -s "$assets_tmp" ]; then
        rm -f "$assets_tmp"
        err "No release assets found for $latest_version"
        write_status "$now" "$current_version" "$latest_version" true "[]" '"No release assets found"'
        return 1
    fi

    local matched=0 downloaded=0 failed=0
    while IFS='|' read -r name url; do
        [ -z "$name" ] && continue
        for pattern in "${ASSET_PATTERNS[@]}"; do
            if echo "$name" | grep -qE "^${pattern}$"; then
                matched=$((matched + 1))
                log "  Downloading $name..."
                if download_asset "$url" "$STAGING_DIR/$name"; then
                    downloaded=$((downloaded + 1))
                else
                    failed=$((failed + 1))
                    err "  Failed to download $name"
                fi
                break
            fi
        done
    done < "$assets_tmp"
    rm -f "$assets_tmp"

    if [ "$matched" -eq 0 ]; then
        err "No matching release assets found for $latest_version"
        write_status "$now" "$current_version" "$latest_version" true "[]" '"No matching release assets found"'
        return 1
    fi
    if [ "$failed" -gt 0 ] || [ "$downloaded" -eq 0 ]; then
        # Do not leave a partial set for the entrypoint to apply on the next restart.
        rm -f "$STAGING_DIR"/*
        err "Failed to download all release artifacts ($downloaded/$matched succeeded)"
        write_status "$now" "$current_version" "$latest_version" true "[]" '"Failed to download release artifacts"'
        return 1
    fi

    # Build staged artifacts JSON from what's actually in the staging dir
    local staged_json
    staged_json=$(ls -1 "$STAGING_DIR" 2>/dev/null | python3 -c "
import json, sys
print(json.dumps([l.strip() for l in sys.stdin if l.strip()]))
" 2>/dev/null || echo "[]")

    write_status "$now" "$current_version" "$latest_version" true "$staged_json" "null"
    log "Staged $downloaded artifact(s). Restart the container to apply."
    return 0
}

# ---- Apply staged updates (called by entrypoint on startup) ----

do_apply() {
    if auto_update_disabled; then
        log "Auto-update disabled; keeping the installed build"
        return 0
    fi
    if [ ! -d "$STAGING_DIR" ] || [ -z "$(ls -A "$STAGING_DIR" 2>/dev/null)" ]; then
        return 0  # nothing staged
    fi

    log "Applying staged updates..."
    cd /home/akiba

    # Locate staged artifacts
    local daemon_zip fw_zip utils_jar
    daemon_zip=$(find "$STAGING_DIR" -name 'akiba_db_daemon-*.zip' 2>/dev/null | head -1)
    # Framework zip may be named akiba-*.zip or akiba_framework-*.zip
    fw_zip=$(find "$STAGING_DIR" \( -name 'akiba-*.zip' -o -name 'akiba_framework-*.zip' \) 2>/dev/null | head -1)
    utils_jar=$(find "$STAGING_DIR" -name 'amod-AkibaUtils-*.jar' 2>/dev/null | head -1)

    # --- Daemon ---
    if [ -n "$daemon_zip" ] && [ -f "$daemon_zip" ]; then
        local dd
        dd=$(basename "$daemon_zip" .zip)
        log "  Updating daemon: $dd"
        rm -rf "/home/akiba/$dd"
        if ! unzip -q -o "$daemon_zip" -d /home/akiba; then
            log "  could not unpack $dd; the installed daemon is untouched"
            rm -rf "/home/akiba/$dd"
        elif [ ! -x "/home/akiba/$dd/bin/akiba_db_daemon" ] || [ ! -d "/home/akiba/$dd/resources" ]; then
            # A zip holding only lib/ would leave the daemon without a launcher or its
            # SQL: it has to be a complete install, or it does not replace one.
            log "  $dd is not a complete install (no bin/, no resources/); keeping the installed daemon"
            rm -rf "/home/akiba/$dd"
        else
            rm -rf akiba_db_daemon_old
            [ -d akiba_db_daemon ] && mv akiba_db_daemon akiba_db_daemon_old
            mv "/home/akiba/$dd" akiba_db_daemon
            rm -rf akiba_db_daemon_old
        fi
    fi

    # --- Framework (preserve ghidra_projects/) ---
    if [ -n "$fw_zip" ] && [ -f "$fw_zip" ]; then
        local fd
        fd=$(basename "$fw_zip" .zip)
        log "  Updating framework: $fd"
        rm -rf "/home/akiba/$fd"
        if ! unzip -q -o "$fw_zip" -d /home/akiba; then
            log "  could not unpack $fd; the installed framework is untouched"
            rm -rf "/home/akiba/$fd"
        elif [ ! -x "/home/akiba/$fd/bin/akiba" ]; then
            log "  $fd has no launcher; keeping the installed framework"
            rm -rf "/home/akiba/$fd"
        else
            rm -rf akiba_framework_old ghidra_projects_rescue
            if [ -d akiba_framework ]; then
                if [ -d akiba_framework/ghidra_projects ]; then
                    mv akiba_framework/ghidra_projects ghidra_projects_rescue
                fi
                if [ -d akiba_framework/modules ]; then
                    mv akiba_framework/modules modules_rescue
                fi
                mv akiba_framework akiba_framework_old
            fi
            mv "/home/akiba/$fd" akiba_framework
            if [ -d ghidra_projects_rescue ]; then
                mv ghidra_projects_rescue akiba_framework/ghidra_projects
            fi
            if [ -d modules_rescue ]; then
                mv modules_rescue akiba_framework/modules
            fi
            # A release carries the built web interface beside the launcher.
            if [ -d akiba_framework/frontend ]; then
                rm -rf /home/akiba/akiba_frontend/dist.prev
                [ -d /home/akiba/akiba_frontend/dist ] &&
                    mv /home/akiba/akiba_frontend/dist /home/akiba/akiba_frontend/dist.prev
                mv akiba_framework/frontend /home/akiba/akiba_frontend/dist
            fi
            rm -rf akiba_framework_old
        fi
    fi

    # --- Util mod ---
    if [ -n "$utils_jar" ] && [ -f "$utils_jar" ]; then
        log "  Updating util mod: $(basename "$utils_jar")"
        mkdir -p akiba_framework/modules
        rm -f akiba_framework/modules/amod-AkibaUtils-*.jar
        cp "$utils_jar" akiba_framework/modules/
    fi

    # Update version file from status.json
    local new_version
    new_version=$(python3 -c "
import json
try:
    data = json.load(open('$STATUS_FILE'))
    print(data.get('latestVersion', ''))
except: print('')
" 2>/dev/null || echo "")
    if [ -n "$new_version" ]; then
        echo "$new_version" > "$VERSION_FILE"
        log "  Version updated to $new_version"
    fi

    # Clean up staging
    rm -rf "$STAGING_DIR"/*
    log "Updates applied successfully."
}

# ---- Main ----

case "${1:-}" in
    --daemon)
        log "Starting daemon mode (check every $((CHECK_INTERVAL_SECONDS / 3600))h)..."
        # Run an initial check shortly after startup, then loop.
        sleep 30
        while true; do
            do_check || true
            sleep "$CHECK_INTERVAL_SECONDS"
        done
        ;;
    --check)
        do_check
        ;;
    --apply)
        do_apply
        ;;
    --disable)
        mkdir -p "$UPDATE_DIR" && : > "$DISABLE_FILE"
        log "Auto-update disabled ($DISABLE_FILE)"
        ;;
    --enable)
        rm -f "$DISABLE_FILE"
        log "Auto-update enabled"
        ;;
    *)
        echo "Usage: auto_update.sh [--daemon|--check|--apply|--disable|--enable]"
        echo "  --daemon   Background periodic checker (every 3 days)"
        echo "  --check    One-shot check + download (manual trigger)"
        echo "  --apply    Apply staged updates (entrypoint startup)"
        exit 1
        ;;
esac
