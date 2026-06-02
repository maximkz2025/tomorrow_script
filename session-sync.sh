#!/usr/bin/env bash
#
# session-sync.sh — back up & restore Safari + Cursor + VSCode login state on macOS.
#
# Designed for Guest accounts where the home directory is wiped on logout,
# and where you may sit down at a *different* iMac every time. Unlike Chrome,
# Safari stores cookies in ~/Library/Containers/com.apple.Safari/Data/Library
# /Cookies/Cookies.binarycookies in plain (un-keyed) form, and localStorage /
# IndexedDB are also un-encrypted on disk. That means a straight file copy is
# enough to carry your logged-in sessions and open tabs to ANY Mac.
#
# Usage:
#   ./session-sync.sh backup  [DIR]   # default DIR = ~/Downloads
#   ./session-sync.sh restore [DIR]
#
# The archive (DIR/session-sync.tar.gz.enc) is encrypted with a password you
# choose. KEEP THAT PASSWORD SAFE — it protects all your sessions.

set -euo pipefail

CMD="${1:-}"
DEST="${2:-$HOME/Downloads}"
ARCHIVE_NAME="session-sync.tar.gz.enc"
INCLUDE_CURSOR_KEYCHAIN="${INCLUDE_CURSOR_KEYCHAIN:-0}"
INCLUDE_VSCODE_KEYCHAIN="${INCLUDE_VSCODE_KEYCHAIN:-0}"

# ---- Cursor ------------------------------------------------------------------
APP_SUPPORT="$HOME/Library/Application Support"
CURSOR_REL="Cursor"
CURSOR_DIR="$APP_SUPPORT/$CURSOR_REL"

# ---- VSCode ------------------------------------------------------------------
VSCODE_REL="Code"
VSCODE_DIR="$APP_SUPPORT/$VSCODE_REL"

# ---- Safari ------------------------------------------------------------------
# Safari splits its data across several roots. We back them up as separate tar
# entries to avoid following the symlinks that live inside the sandbox
# container (Desktop, Downloads, Movies, etc. are symlinked into the container
# root and would balloon the archive / overwrite real data on restore).
SAFARI_LIB_REL="Safari"                                              # under ~/Library
SAFARI_LIB_DIR="$HOME/Library/$SAFARI_LIB_REL"

SAFARI_CONTAINER_REL="Containers/com.apple.Safari/Data/Library"      # under ~/Library
SAFARI_CONTAINER_DIR="$HOME/Library/$SAFARI_CONTAINER_REL"

SAFARI_GROUP_REL="Group Containers/group.com.apple.Safari.SandboxBroker"  # under ~/Library
SAFARI_GROUP_DIR="$HOME/Library/$SAFARI_GROUP_REL"

# Loose preference plists that live directly under ~/Library/Preferences
SAFARI_PREF_FILES=(
  "com.apple.Safari.PasswordBreachAgent.plist"
  "com.apple.Safari.SafeBrowsing.plist"
  "com.apple.SafariBookmarksSyncAgent.plist"
)

# Folders that are pure cache / can be regenerated. Excluded from the archive
# to keep it small and fast.
TAR_EXCLUDES=(
  --exclude='Cache'
  --exclude='Cache_Data'
  --exclude='Code Cache'
  --exclude='CodeCache'
  --exclude='GPUCache'
  --exclude='ShaderCache'
  --exclude='GrShaderCache'
  --exclude='DawnCache'
  --exclude='DawnGraphiteCache'
  --exclude='DawnWebGPUCache'
  --exclude='component_crx_cache'
  --exclude='extensions_crx_cache'
  --exclude='Crashpad'
  --exclude='CachedData'
  --exclude='CachedExtensions'
  --exclude='CachedExtensionVSIXs'
  --exclude='CachedProfilesData'
  --exclude='Favicon Cache'
  --exclude='Metadata Cache'
  --exclude='Touch Icons Cache'
  --exclude='Image Cache'
  --exclude='ImageIO'
  --exclude='logs'
  --exclude='Service Worker/CacheStorage'
  --exclude='Service Worker/ScriptCache'
  --exclude='BrowserMetrics'
  --exclude='optimization_guide_*'
  --exclude='segmentation_platform'
  --exclude='*.log'
  --exclude='*.log.old'
)

c_red()   { printf '\033[31m%s\033[0m\n' "$*"; }
c_grn()   { printf '\033[32m%s\033[0m\n' "$*"; }
c_yel()   { printf '\033[33m%s\033[0m\n' "$*"; }
c_dim()   { printf '\033[2m%s\033[0m\n' "$*"; }
banner()  { printf '\033[1;36m==> %s\033[0m\n' "$*"; }

usage() {
  cat <<EOF
session-sync.sh — back up & restore Safari + Cursor + VSCode logins

  $0 backup  [DIR]   save sessions   -> DIR/$ARCHIVE_NAME
  $0 restore [DIR]   restore from    DIR/$ARCHIVE_NAME

  DIR defaults to ~/Downloads.

The archive is encrypted with a password you'll be asked to enter.

Optional:
  INCLUDE_CURSOR_KEYCHAIN=1  also copy "Cursor Safe Storage" from Keychain.
                             This may show a macOS password prompt.
  INCLUDE_VSCODE_KEYCHAIN=1  also copy "Code Safe Storage" from Keychain.
                             This may show a macOS password prompt.
EOF
}

warn_if_inside_editor() {
  # If this script runs inside Cursor's or VSCode's integrated terminal,
  # quitting that app will kill the script. Force the user to use Terminal.app.
  # NOTE: both Cursor and VSCode set TERM_PROGRAM=vscode, so that check
  # covers both editors.
  if [[ "${TERM_PROGRAM:-}" == "vscode" ]] || [[ -n "${CURSOR_TRACE_ID:-}" ]] \
     || [[ "${__CFBundleIdentifier:-}" == *"Cursor"* ]] \
     || [[ "${__CFBundleIdentifier:-}" == *"VSCode"* ]]; then
    c_red "✗ Looks like you're running this inside Cursor's or VSCode's terminal."
    c_red "  This script needs to quit those apps — that would kill itself."
    c_yel "  Open Terminal.app (Spotlight → 'Terminal') and run it from there."
    exit 1
  fi
}

quit_apps() {
  banner "Quitting Safari, Cursor and VSCode (gracefully)"
  osascript -e 'tell application "Safari" to quit' 2>/dev/null || true
  osascript -e 'tell application "Cursor" to quit' 2>/dev/null || true
  osascript -e 'tell application "Visual Studio Code" to quit' 2>/dev/null || true

  for _ in $(seq 1 20); do
    if ! pgrep -f "Safari.app/Contents/MacOS/Safari" >/dev/null 2>&1 \
       && ! pgrep -f "Cursor.app/Contents/MacOS/Cursor" >/dev/null 2>&1 \
       && ! pgrep -f "Visual Studio Code.app/Contents/MacOS/Electron" >/dev/null 2>&1; then
      break
    fi
    sleep 0.5
  done

  pkill -9 -f "Safari.app/Contents/MacOS/Safari" 2>/dev/null || true
  pkill -9 -f "Cursor.app/Contents/MacOS/Cursor" 2>/dev/null || true
  pkill -9 -f "Visual Studio Code.app/Contents/MacOS/Electron" 2>/dev/null || true
  # SafariBookmarksSyncAgent / com.apple.Safari.SearchHelper etc. also hold
  # locks on the SQLite files; kick them too.
  pkill -9 -f "com.apple.Safari" 2>/dev/null || true
  sleep 1
}

dump_keychain() {
  local service="$1" out_file="$2"
  if security find-generic-password -s "$service" -w >"$out_file" 2>/dev/null; then
    [[ -s "$out_file" ]] && return 0
  fi
  rm -f "$out_file"
  return 1
}

restore_keychain() {
  local service="$1" account="$2" key_file="$3"
  [[ -f "$key_file" ]] || return 1
  local pw
  pw=$(cat "$key_file")
  [[ -n "$pw" ]] || return 1
  security delete-generic-password -s "$service" >/dev/null 2>&1 || true
  security add-generic-password -a "$account" -s "$service" -w "$pw"
}

require_tools() {
  command -v openssl  >/dev/null 2>&1 || { c_red "openssl not found";  exit 1; }
  command -v tar      >/dev/null 2>&1 || { c_red "tar not found";      exit 1; }
  command -v rsync    >/dev/null 2>&1 || { c_red "rsync not found";    exit 1; }
  if [[ "$INCLUDE_CURSOR_KEYCHAIN" == "1" ]] || [[ "$INCLUDE_VSCODE_KEYCHAIN" == "1" ]]; then
    command -v security >/dev/null 2>&1 || { c_red "security not found"; exit 1; }
  fi
}

# Start Safari just long enough for macOS to materialise its sandbox container
# (the symlinks under ~/Library/Containers/com.apple.Safari/Data are created
# lazily on first launch). Then kill it so we can overwrite the data.
prime_safari_container() {
  if [[ -d "$SAFARI_CONTAINER_DIR" ]]; then
    return 0
  fi
  banner "Priming Safari sandbox container (first launch on this Mac)"
  open -gj -a Safari >/dev/null 2>&1 || true
  for _ in $(seq 1 20); do
    [[ -d "$SAFARI_CONTAINER_DIR" ]] && break
    sleep 0.5
  done
  osascript -e 'tell application "Safari" to quit' 2>/dev/null || true
  sleep 1
  pkill -9 -f "Safari.app/Contents/MacOS/Safari" 2>/dev/null || true
  pkill -9 -f "com.apple.Safari" 2>/dev/null || true
  sleep 1
}

cmd_backup() {
  warn_if_inside_editor
  require_tools
  mkdir -p "$DEST"

  quit_apps

  local stagedir
  stagedir=$(mktemp -d)
  trap 'rm -rf "$stagedir"' EXIT

  if [[ "$INCLUDE_CURSOR_KEYCHAIN" == "1" ]]; then
    banner "Reading Keychain encryption key (Cursor)"
    # Safari doesn't use a "Safe Storage" key — cookies & localStorage are on
    # disk un-keyed. Cursor keychain export is optional because guest/macOS
    # may show an auth prompt.
    if dump_keychain "Cursor Safe Storage" "$stagedir/cursor.key"; then
      c_grn "  ✓ Cursor Safe Storage saved"
    else
      c_yel "  ✗ Cursor Safe Storage not found or denied (skipping)"
    fi
  else
    c_dim "  • skipping Cursor Keychain export (INCLUDE_CURSOR_KEYCHAIN=0)"
  fi

  if [[ "$INCLUDE_VSCODE_KEYCHAIN" == "1" ]]; then
    banner "Reading Keychain encryption key (VSCode)"
    if dump_keychain "Code Safe Storage" "$stagedir/vscode.key"; then
      c_grn "  ✓ Code Safe Storage saved"
    else
      c_yel "  ✗ Code Safe Storage not found or denied (skipping)"
    fi
  else
    c_dim "  • skipping VSCode Keychain export (INCLUDE_VSCODE_KEYCHAIN=0)"
  fi

  # Stage Safari preference plists into a flat folder so restore is trivial.
  local prefs_staged=0
  mkdir -p "$stagedir/SafariPrefs"
  for f in "${SAFARI_PREF_FILES[@]}"; do
    if [[ -f "$HOME/Library/Preferences/$f" ]]; then
      cp -p "$HOME/Library/Preferences/$f" "$stagedir/SafariPrefs/"
      prefs_staged=$((prefs_staged + 1))
    fi
  done
  if (( prefs_staged > 0 )); then
    c_grn "  ✓ Staged $prefs_staged Safari preference plist(s)"
  fi

  # Build the list of tar inputs. -C switches the working directory so the
  # paths stored inside the archive stay clean / relative.
  local tar_paths=(-C "$stagedir" .)

  if [[ -d "$SAFARI_LIB_DIR" ]]; then
    tar_paths+=(-C "$HOME/Library" "$SAFARI_LIB_REL")
    c_dim "  • will include: $SAFARI_LIB_DIR"
  else
    c_yel "  ✗ Safari profile not found at $SAFARI_LIB_DIR"
  fi

  if [[ -d "$SAFARI_CONTAINER_DIR" ]]; then
    tar_paths+=(-C "$HOME/Library" "$SAFARI_CONTAINER_REL")
    c_dim "  • will include: $SAFARI_CONTAINER_DIR"
  else
    c_yel "  ✗ Safari container not found at $SAFARI_CONTAINER_DIR"
    c_yel "    Launch Safari once before running backup."
  fi

  if [[ -d "$SAFARI_GROUP_DIR" ]]; then
    tar_paths+=(-C "$HOME/Library" "$SAFARI_GROUP_REL")
    c_dim "  • will include: $SAFARI_GROUP_DIR"
  fi

  if [[ -d "$CURSOR_DIR" ]]; then
    tar_paths+=(-C "$APP_SUPPORT" "$CURSOR_REL")
    c_dim "  • will include: $CURSOR_DIR"
  else
    c_yel "  ✗ Cursor data not found at $CURSOR_DIR"
  fi

  if [[ -d "$VSCODE_DIR" ]]; then
    tar_paths+=(-C "$APP_SUPPORT" "$VSCODE_REL")
    c_dim "  • will include: $VSCODE_DIR"
  else
    c_yel "  ✗ VSCode data not found at $VSCODE_DIR"
  fi

  local out="$DEST/$ARCHIVE_NAME"
  banner "Encrypting archive (you will enter a password TWICE)"
  c_yel "Remember this password — you'll need it to restore."
  echo

  tar -czf - "${TAR_EXCLUDES[@]}" "${tar_paths[@]}" \
    | openssl enc -aes-256-cbc -pbkdf2 -iter 600000 -salt -out "$out"

  local size
  size=$(du -h "$out" | cut -f1)
  echo
  c_grn "✅  Backup ready: $out  ($size)"
  echo "    Take this file AND a copy of $0 with you (Telegram/email/etc)."
}

cmd_restore() {
  warn_if_inside_editor
  require_tools

  local archive="$DEST/$ARCHIVE_NAME"
  [[ -f "$archive" ]] || { c_red "Not found: $archive"; exit 1; }

  quit_apps
  prime_safari_container

  # Re-quit in case priming left agents running.
  quit_apps

  local tmp
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT

  banner "Decrypting archive"
  openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -in "$archive" \
    | tar -C "$tmp" -xzf -

  if [[ "$INCLUDE_CURSOR_KEYCHAIN" == "1" ]]; then
    banner "Restoring Keychain encryption key (Cursor)"
    if restore_keychain "Cursor Safe Storage" "Cursor" "$tmp/cursor.key"; then
      c_grn "  ✓ Cursor Safe Storage restored"
    else
      c_yel "  ✗ Cursor Safe Storage not in archive"
    fi
  else
    c_dim "  • skipping Cursor Keychain restore (INCLUDE_CURSOR_KEYCHAIN=0)"
  fi

  if [[ "$INCLUDE_VSCODE_KEYCHAIN" == "1" ]]; then
    banner "Restoring Keychain encryption key (VSCode)"
    if restore_keychain "Code Safe Storage" "Code" "$tmp/vscode.key"; then
      c_grn "  ✓ Code Safe Storage restored"
    else
      c_yel "  ✗ Code Safe Storage not in archive"
    fi
  else
    c_dim "  • skipping VSCode Keychain restore (INCLUDE_VSCODE_KEYCHAIN=0)"
  fi

  if [[ -d "$tmp/SafariPrefs" ]]; then
    banner "Restoring Safari preference plists"
    mkdir -p "$HOME/Library/Preferences"
    local restored=0
    for f in "$tmp/SafariPrefs/"*; do
      [[ -e "$f" ]] || continue
      cp -p "$f" "$HOME/Library/Preferences/"
      restored=$((restored + 1))
    done
    c_grn "  ✓ Restored $restored preference plist(s)"
  fi

  if [[ -d "$tmp/$SAFARI_LIB_REL" ]]; then
    banner "Restoring Safari profile (~/Library/$SAFARI_LIB_REL)"
    mkdir -p "$SAFARI_LIB_DIR"
    rsync -a --delete "$tmp/$SAFARI_LIB_REL/" "$SAFARI_LIB_DIR/"
    c_grn "  ✓ Safari profile restored"
  fi

  if [[ -d "$tmp/$SAFARI_CONTAINER_REL" ]]; then
    banner "Restoring Safari sandbox data (cookies, tabs, prefs)"
    mkdir -p "$SAFARI_CONTAINER_DIR"
    rsync -a --delete "$tmp/$SAFARI_CONTAINER_REL/" "$SAFARI_CONTAINER_DIR/"
    c_grn "  ✓ Safari sandbox data restored"
  fi

  if [[ -d "$tmp/$SAFARI_GROUP_REL" ]]; then
    banner "Restoring Safari group container"
    mkdir -p "$SAFARI_GROUP_DIR"
    rsync -a --delete "$tmp/$SAFARI_GROUP_REL/" "$SAFARI_GROUP_DIR/"
    c_grn "  ✓ Safari group container restored"
  fi

  if [[ -d "$tmp/$CURSOR_REL" ]]; then
    banner "Restoring Cursor data"
    mkdir -p "$CURSOR_DIR"
    rsync -a --delete "$tmp/$CURSOR_REL/" "$CURSOR_DIR/"
    c_grn "  ✓ Cursor data restored"
  fi

  if [[ -d "$tmp/$VSCODE_REL" ]]; then
    banner "Restoring VSCode data"
    mkdir -p "$VSCODE_DIR"
    rsync -a --delete "$tmp/$VSCODE_REL/" "$VSCODE_DIR/"
    c_grn "  ✓ VSCode data restored"
  fi

  echo
  c_grn "✅  Done. Launch Safari, Cursor and VSCode — you should already be logged in."
  c_dim "    Tip: Safari → ⌘, → General → Safari opens with: 'All windows from last session'"
  c_dim "         to bring tabs back automatically."
}

case "$CMD" in
  backup)            cmd_backup  ;;
  restore)           cmd_restore ;;
  -h|--help|help|"") usage       ;;
  *)                 usage; exit 1 ;;
esac
