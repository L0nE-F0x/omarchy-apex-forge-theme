#!/usr/bin/env bash
# Apex Forge — Omarchy theme + lonefox.living-wallpaper installer
# Local:    ./install.sh
# One line: curl -fsSL https://raw.githubusercontent.com/L0nE-F0x/omarchy-apex-forge-theme/main/install.sh | bash
#
# Options (environment variables):
#   APEX_FORGE_NO_ACTIVATE=1   install the files but don't switch to the theme or restart the shell
#   APEX_FORGE_REPO=<url>     clone from a different repo/fork (one-line mode only)
#   APEX_FORGE_REF=<branch>   branch to clone (default: main)
set -euo pipefail

REPO_URL="${APEX_FORGE_REPO:-https://github.com/L0nE-F0x/omarchy-apex-forge-theme.git}"
REPO_REF="${APEX_FORGE_REF:-main}"
THEME_SLUG="apex-forge"
THEME_NAME="Apex Forge"
PLUGIN_ID="lonefox.living-wallpaper"

CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/omarchy"
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/omarchy-apex-forge-backups"
THEME_DEST="$CONFIG_DIR/themes/$THEME_SLUG"
PLUGIN_DEST="$CONFIG_DIR/plugins/$PLUGIN_ID"
SHELL_JSON="$CONFIG_DIR/shell.json"

say()  { printf '\033[1;33m[apex-forge]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;31m[apex-forge]\033[0m %s\n' "$*" >&2; }
die()  { warn "$*"; exit 1; }

TMP_DIR=""
cleanup() { if [[ -n "$TMP_DIR" && -d "$TMP_DIR" ]]; then rm -rf "$TMP_DIR"; fi; return 0; }
trap cleanup EXIT

# ---------------------------------------------------------------- locate files
SRC=""
if [[ -n "${BASH_SOURCE[0]:-}" && -f "${BASH_SOURCE[0]}" ]]; then
  HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  if [[ -d "$HERE/theme" && -d "$HERE/plugin/$PLUGIN_ID" ]]; then
    SRC="$HERE"
  fi
fi

if [[ -z "$SRC" ]]; then
  command -v git >/dev/null 2>&1 || die "git is required for the one-line install (install git, or clone the repo and run ./install.sh)."
  TMP_DIR="$(mktemp -d -t apex-forge-install.XXXXXX)"
  say "Downloading Apex Forge from $REPO_URL ($REPO_REF)…"
  git clone --quiet --depth 1 --branch "$REPO_REF" "$REPO_URL" "$TMP_DIR/repo" \
    || die "Could not clone $REPO_URL"
  SRC="$TMP_DIR/repo"
  [[ -d "$SRC/theme" && -d "$SRC/plugin/$PLUGIN_ID" ]] || die "Downloaded repo is missing theme/ or plugin/$PLUGIN_ID/"
fi

command -v python3 >/dev/null 2>&1 || die "python3 is required to update shell.json safely."

# ---------------------------------------------------------------- back up
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="$CACHE_DIR/$STAMP-$$"
mkdir -p "$BACKUP"
backed_up=0
if [[ -e "$THEME_DEST" ]]; then cp -a "$THEME_DEST" "$BACKUP/theme-$THEME_SLUG"; backed_up=1; fi
if [[ -e "$PLUGIN_DEST" ]]; then cp -a "$PLUGIN_DEST" "$BACKUP/plugin-$PLUGIN_ID"; backed_up=1; fi
if [[ -f "$SHELL_JSON" ]]; then cp -a "$SHELL_JSON" "$BACKUP/shell.json"; backed_up=1; fi
if (( backed_up )); then
  say "Backed up existing files to $BACKUP"
else
  rmdir "$BACKUP" 2>/dev/null || true
fi

# ---------------------------------------------------------------- copy files
mkdir -p "$CONFIG_DIR/themes" "$CONFIG_DIR/plugins"
rm -rf "$THEME_DEST" "$PLUGIN_DEST"
cp -a "$SRC/theme" "$THEME_DEST"
cp -a "$SRC/plugin/$PLUGIN_ID" "$PLUGIN_DEST"
say "Installed theme  -> $THEME_DEST"
say "Installed plugin -> $PLUGIN_DEST"

# ---------------------------------------------------------------- register plugin
python3 - "$SHELL_JSON" "$PLUGIN_ID" <<'PY'
import json, os, sys, tempfile

path, plugin_id = sys.argv[1], sys.argv[2]

if os.path.exists(path):
    with open(path, encoding="utf-8") as f:
        raw = f.read()
    try:
        cfg = json.loads(raw) if raw.strip() else {}
    except json.JSONDecodeError as e:
        sys.exit(f"shell.json is not valid JSON ({e}); left unchanged. Backup is in the backups folder.")
    if not isinstance(cfg, dict):
        sys.exit("shell.json is not a JSON object; left unchanged.")
else:
    cfg = {"version": 1}

plugins = cfg.get("plugins")
if plugins is None:
    plugins = []
    cfg["plugins"] = plugins
if not isinstance(plugins, list):
    sys.exit("shell.json 'plugins' is not a list; left unchanged.")

def entry_id(e):
    return e.get("id") if isinstance(e, dict) else e

changed = False
if not any(entry_id(e) == plugin_id for e in plugins):
    plugins.append({"id": plugin_id})
    changed = True

disabled = cfg.get("disabledPlugins")
if isinstance(disabled, list) and plugin_id in disabled:
    cfg["disabledPlugins"] = [d for d in disabled if d != plugin_id]
    changed = True

if changed or not os.path.exists(path):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    real = os.path.realpath(path)
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(real), prefix=".shell.json.")
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(cfg, f, indent=2, ensure_ascii=False)
        f.write("\n")
    if os.path.exists(real):
        os.chmod(tmp, os.stat(real).st_mode & 0o777)
    os.replace(tmp, real)
    print(f"[apex-forge] Registered {plugin_id} in {path}")
else:
    print(f"[apex-forge] {plugin_id} already registered in {path}")
PY

# ---------------------------------------------------------------- activate
if [[ "${APEX_FORGE_NO_ACTIVATE:-0}" == "1" ]]; then
  say "Skipping activation (APEX_FORGE_NO_ACTIVATE=1)."
else
  if command -v omarchy-theme-set >/dev/null 2>&1; then
    say "Applying the $THEME_NAME theme…"
    omarchy-theme-set "$THEME_NAME" || warn "omarchy-theme-set failed; pick '$THEME_NAME' from the theme menu."
  fi
  if command -v omarchy-restart-shell >/dev/null 2>&1; then
    say "Restarting the Omarchy shell…"
    omarchy-restart-shell || warn "omarchy-restart-shell failed; log out and back in to load the plugin."
  fi
fi

say "Done. Enjoy Apex Forge · Singularity City!"
