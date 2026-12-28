# Steam Deck Sunshine Installer

One-click installer for Sunshine on **Steam Deck (SteamOS)** — Gaming Mode KMS + Desktop Mode KWin auto-switching with VA-API hardware encoding.

## Prerequisites
- **OS**: SteamOS on Steam Deck.
- **No pre-installed Sunshine required**: This script automatically downloads and extracts the latest official Sunshine AppImage from GitHub Releases.
- **sudo password**: Must be set in advance (run `passwd` in Konsole if you have never set one).
- **Internet connection**: Required during installation to download the latest Sunshine AppImage.
- **No conflicting Sunshine**: If you previously installed Sunshine (e.g., via Discover / Flatpak), stop or uninstall it first to avoid port conflicts (`47984-47990`).

## Key Features
- **Auto Mode Switching (`sunshine-launcher.sh`)**: Uses `capture = kms` in Gaming Mode and automatically switches to `capture = kwin` (KWin ScreenCast) in Desktop Mode so the portrait LCD (`800x1280`) streams in landscape (`1280x800`).
- **Boot-Safe & Mode-Switch Recovery**: Waits for active DRM, `gamescope-wl` (`:0`), or `kwin_wayland` readiness, and automatically restarts `sunshine-kms` if KMS `CapPrm` capabilities are dropped after returning from Desktop Mode.
- **Gamescope Composite & Audio Restore**: Automatically toggles `GAMESCOPE_COMPOSITE_FORCE` and restores Steam Deck speakers on disconnect.

## Install (Download & Run)
```bash
curl -fLO https://raw.githubusercontent.com/kim-hyunchul/steamdeck-sunshine/main/install-steamdeck-sunshine.sh
chmod +x install-steamdeck-sunshine.sh
./install-steamdeck-sunshine.sh
```
*(Or download `install-steamdeck-sunshine.sh` directly and run `./install-steamdeck-sunshine.sh`.)*

## After Install
1. Open `https://<STEAMDECK_IP>:47990` and create an account.
2. Pair Moonlight using the 4-digit PIN.
3. Set Moonlight **Video Codec** to **Auto** or **H.264**.
4. **Sleep Mode note**: Moonlight cannot connect while the Steam Deck is suspended. Keep the Deck awake (e.g., disable auto-suspend while plugged in) if you need on-demand remote access.

## Uninstall
```bash
./install-steamdeck-sunshine.sh --uninstall
```