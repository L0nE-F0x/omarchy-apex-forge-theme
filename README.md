# Apex Forge

Singularity City, alive on your desktop.

A dark [Omarchy](https://omarchy.org) theme built around a futuristic city beneath a
glowing black hole, with a **living wallpaper**: the still changes with the time of
day, and the `lonefox.living-wallpaper` plugin animates the black hole's accretion
disk, a metro train, road traffic and evening lighting on top.

![Apex Forge preview](theme/preview.png)

![Morning, afternoon, evening and night](theme/day-cycle.jpg)

## Install

One line:

```sh
curl -fsSL https://raw.githubusercontent.com/L0nE-F0x/omarchy-apex-forge-theme/main/install.sh | bash
```

Or clone and run it yourself:

```sh
git clone https://github.com/L0nE-F0x/omarchy-apex-forge-theme.git
cd omarchy-apex-forge-theme
bash install.sh
```

The installer:

1. Backs up any existing `apex-forge` theme, `lonefox.living-wallpaper` plugin and
   `shell.json` to `~/.cache/omarchy-apex-forge-backups/<timestamp>/`.
2. Copies the theme to `~/.config/omarchy/themes/apex-forge`.
3. Copies the plugin to `~/.config/omarchy/plugins/lonefox.living-wallpaper`.
4. Registers `{"id": "lonefox.living-wallpaper"}` in the top-level `plugins` list of
   `~/.config/omarchy/shell.json`, leaving your other plugins and settings alone.
5. Runs `omarchy-theme-set "Apex Forge"` and `omarchy-restart-shell`.

To install the files without switching theme or restarting the shell:

```sh
APEX_FORGE_NO_ACTIVATE=1 bash install.sh
```

> Don't use `omarchy theme install <repo-url>` for this repo: it only installs a
> theme folder and would miss the living-wallpaper plugin. Use `install.sh`.

### Requirements

- Omarchy with the Quickshell-based Omarchy shell (tested on Omarchy 4.5/4.6).
- `git` (for the one-line install) and `python3` (for editing `shell.json`).
- Optional: `cava` for the audio-reactive beat, and `inotify-tools` for instant
  wallpaper-change detection. The plugin still works without them, just without
  those extras.

## What's Included

**`theme/`** — the Apex Forge theme

- `backgrounds/`: four complete stills, `morning.png`, `afternoon.png`,
  `evening.png` and `night.png` (2560×1440). Omarchy's existing
  `omarchy-timed-bg.timer` picks morning at 05:00, afternoon at 12:00, evening at
  17:00 and night at 21:00 local time.
- `living/living.json`: tells the plugin to use the `singularity-city` renderer.
- `colors.toml`, `shell.toml`, `ghostty.conf`, `btop.theme`, `icons.theme`:
  the dark palette with copper/orange accents for the shell, terminal and btop.
- `unlock.png`, `preview-unlock.png`: lock/unlock screen artwork.
- `preview.png`, `day-cycle.jpg`, `Artwork.md`: previews and notes on the artwork.

**`plugin/lonefox.living-wallpaper/`** — Living Wallpaper plugin v3.4.0

- Draws the accretion disk, metro, traffic and sign on a separate layer that
  ignores pointer input.
- Pauses while windows cover the desktop and follows the shell's reduced-motion
  setting.
- Reacts to weather, notifications and (with `cava`) audio.

To keep only the automatic stills, change `"renderer"` in
`~/.config/omarchy/themes/apex-forge/living/living.json` from `singularity-city`
to `static`.

Plugin settings go inline on its entry in `~/.config/omarchy/shell.json`, for example:

```json
{ "id": "lonefox.living-wallpaper", "fps": 30, "weather": "auto", "audio": true }
```

## Uninstall

```sh
curl -fsSL https://raw.githubusercontent.com/L0nE-F0x/omarchy-apex-forge-theme/main/uninstall.sh | bash
```

or, from a clone, `bash uninstall.sh`.

This backs up and then removes the theme, the plugin and its `shell.json` entry.
If Apex Forge is the active theme, it switches to Omarchy's default theme first.
To keep the living-wallpaper plugin for other themes, run
`APEX_FORGE_KEEP_PLUGIN=1 bash uninstall.sh`.
