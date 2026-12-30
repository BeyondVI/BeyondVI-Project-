# BeyondVI — Installation Guide

**Version:** 0.1.1 Early Beta

## Requirements

- GTA VI
- A working VISE (VI Script Extender) installation
- VISE UI Kit (the `ui_kit` module provided by VISE)

VISE and its UI Kit are not included in this package.

## Installation

1. Download the BeyondVI release package (the mod ZIP asset, rather than the automatically generated source code archive).
2. Extract the archive using Windows Explorer, 7-Zip or WinRAR.
3. Locate the Scripts directory created by your VISE installation.
4. Copy the contents of the extracted package directly into your VISE Scripts directory.
5. Keep the included script and asset folder names unchanged. Avoid an additional nested package folder unless your VISE setup is configured for it.
6. Launch GTA VI using your existing VISE setup.
7. Press **F6** during gameplay to open the BeyondVI settings menu.

## Correct Folder Structure

```text
Scripts/
├── vice_needs.luau
├── vice_needs_settings.luau
├── vice needs icons/
├── vice_needs_sounds/
└── Vice_Needs_Addiction_Sound/
```

The `vice needs icons/` directory contains the HUD and overdose graphics. The `vice_needs_sounds/` directory contains stomach growl and overdose heartbeat audio. The `Vice_Needs_Addiction_Sound/` directory is reserved for future addiction audio and is not currently used by the script.

The included documentation and Discord information files are optional for runtime. The two Luau scripts and asset directories must remain in their expected locations.

## Default Controls

| Action | Key or controller input |
| --- | --- |
| Open / close settings | F6 |
| Pin / unpin HUD gauges | End |
| Display HUD | Z / D-pad down |
| Eat (key-based shortcut) | Page Up |
| Drink (key-based shortcut) | Page Down |
| Controller eat | LB + RB + D-pad Up |
| Controller drink | LB + RB + D-pad Down |

Key-based consumption is optional and can be disabled for a more immersive experience.

## Updating BeyondVI

1. Close the game.
2. Back up your existing BeyondVI settings and any custom assets.
3. Replace the previous BeyondVI scripts and assets with those from the new package, retaining the exact folder names.
4. Review the new settings file before reapplying your custom changes. Do not overwrite a new settings file with an older one.
5. Make sure no duplicate versions of BeyondVI are installed.
6. Launch the game through your usual VISE setup.

## Uninstallation

Close the game and remove the two BeyondVI scripts and the dedicated asset folders listed above. Back up any custom settings or audio if you want to use them again.

Do not remove VISE itself, its UI Kit, or files belonging to other mods.

## Troubleshooting

### The mod does not load

Verify your VISE installation and check `vise.log`.

### HUD icons or visual effects are missing

Check that `vice needs icons/` is directly beside the main script and contains the included PNG files.

### The settings menu does not open

Verify that VISE's UI Kit module is installed and accessible.

### Sound effects are missing

Make sure sounds are enabled and that the included WAV files are present in `vice_needs_sounds/`.

Stomach growl and overdose heartbeat sounds are included. Optional eating and drinking sounds are not included; their expected filenames are:

- `vice_needs_sounds/eat_1.wav`
- `vice_needs_sounds/eat_2.wav`
- `vice_needs_sounds/drink_1.wav`
- `vice_needs_sounds/drink_2.wav`

The mod can run without those optional files.

### Performance issues

Try enabling Low End Mode in the HUD settings. If another graphics mod controls lens effects, competing overrides may affect overdose visuals.

## Reporting Bugs

Please include:

- BeyondVI version
- VISE version
- PC specifications
- Other installed mods
- Description of the issue
- Steps to reproduce
- Latest `vise.log`

Report bugs via GitHub Issues or [BeyondVI Discord Support](https://discord.gg/cDh47BMZH).

---

**BeyondVI — Go Beyond Vanilla.**
