#!/usr/bin/env bash
# Apex Forge — uninstaller
# Local:    ./uninstall.sh
# One line: curl -fsSL https://raw.githubusercontent.com/L0nE-F0x/omarchy-apex-forge-theme/main/uninstall.sh | bash
#
# Removes ~/.config/omarchy/themes/apex-forge, ~/.config/omarchy/plugins/lonefox.living-wallpaper
# and the plugin's entry in ~/.config/omarchy/shell.json, after backing them up to
# ~/.cache/omarchy-apex-forge-backups/<timestamp>-uninstall/.
#
# Options:
#   APEX_FORGE_KEEP_PLUGIN=1   keep the living-wallpaper plugin (other living themes may use it)
set -euo pipefail

THEME_SLUG="apex-forge"
PLUGIN_ID="lonefox.living-wallpaper"

CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/omarchy"
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/omarchy-apex-forge-backups"
THEME_DEST="$CONFIG_DIR/themes/$THEME_SLUG"
PLUGIN_DEST="$CONFIG_DIR/plugins/$PLUGIN_ID"
SHELL_JSON="$CONFIG_DIR/shell.json"
STATE_THEME_NAME="$HOME/.local/state/omarchy/current/theme.name"
KEEP_PLUGIN="${APEX_FORGE_KEEP_PLUGIN:-0}"

say()  { printf '\033[1;33m[apex-forge]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;31m[apex-forge]\033[0m %s\n' "$*" >&2; }
die()  { warn "$*"; exit 1; }

# ---------------------------------------------------------------- back up
BACKUP="$CACHE_DIR/$(date +%Y%m%d-%H%M%S)-$$-uninstall"
mkdir -p "$BACKUP"
backed_up=0
if [[ -e "$THEME_DEST" ]]; then cp -a "$THEME_DEST" "$BACKUP/theme-$THEME_SLUG"; backed_up=1; fi
if [[ "$KEEP_PLUGIN" != "1" && -e "$PLUGIN_DEST" ]]; then cp -a "$PLUGIN_DEST" "$BACKUP/plugin-$PLUGIN_ID"; backed_up=1; fi
if [[ -f "$SHELL_JSON" ]]; then cp -a "$SHELL_JSON" "$BACKUP/shell.json"; backed_up=1; fi
if (( backed_up )); then say "Backed up to $BACKUP"; else rmdir "$BACKUP" 2>/dev/null || true; fi

# ---------------------------------------------------------------- leave the theme if it is active
if [[ -f "$STATE_THEME_NAME" ]] && [[ "$(cat "$STATE_THEME_NAME")" == "$THEME_SLUG" ]]; then
  if command -v omarchy-theme-set >/dev/null 2>&1 && command -v omarchy-theme-default >/dev/null 2>&1; then
    fallback="$(omarchy-theme-default 2>/dev/null || true)"
    if [[ -n "$fallback" && "$fallback" != "$THEME_SLUG" ]]; then
      say "Apex Forge is active; switching to $fallback first…"
      omarchy-theme-set "$fallback" || warn "Could not switch theme; pick another theme from the theme menu."
    fi
  else
    warn "Apex Forge is active; pick another theme from the theme menu after uninstalling."
  fi
fi

# ---------------------------------------------------------------- remove files
if [[ -e "$THEME_DEST" ]]; then rm -rf "$THEME_DEST"; say "Removed $THEME_DEST"; fi
if [[ "$KEEP_PLUGIN" != "1" ]]; then
  if [[ -e "$PLUGIN_DEST" ]]; then rm -rf "$PLUGIN_DEST"; say "Removed $PLUGIN_DEST"; fi

  if [[ -f "$SHELL_JSON" ]]; then
    command -v python3 >/dev/null 2>&1 || die "python3 is required to edit shell.json safely."
    python3 - "$SHELL_JSON" "$PLUGIN_ID" <<'PY'
import json, os, sys, tempfile

path, plugin_id = sys.argv[1], sys.argv[2]
with open(path, encoding="utf-8") as f:
    raw = f.read()
try:
    cfg = json.loads(raw) if raw.strip() else {}
except json.JSONDecodeError as e:
    sys.exit(f"shell.json is not valid JSON ({e}); left unchanged.")
if not isinstance(cfg, dict):
    sys.exit("shell.json is not a JSON object; left unchanged.")

plugins = cfg.get("plugins")
changed = False
if isinstance(plugins, list):
    kept = [e for e in plugins if (e.get("id") if isinstance(e, dict) else e) != plugin_id]
    if len(kept) != len(plugins):
        cfg["plugins"] = kept
        changed = True

if changed:
    real = os.path.realpath(path)
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(real), prefix=".shell.json.")
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(cfg, f, indent=2, ensure_ascii=False)
        f.write("\n")
    os.chmod(tmp, os.stat(real).st_mode & 0o777)
    os.replace(tmp, real)
    print(f"[apex-forge] Removed {plugin_id} from {path}")
else:
    print(f"[apex-forge] {plugin_id} was not listed in {path}")
PY
  fi
else
  say "Keeping the $PLUGIN_ID plugin (APEX_FORGE_KEEP_PLUGIN=1)."
fi

if [[ "$KEEP_PLUGIN" != "1" ]] && command -v omarchy-restart-shell >/dev/null 2>&1; then
  omarchy-restart-shell || warn "omarchy-restart-shell failed; log out and back in."
fi

say "Apex Forge uninstalled."
