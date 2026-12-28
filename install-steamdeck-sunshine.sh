#!/usr/bin/env bash
set -euo pipefail

TARGET_USER="${SUDO_USER:-$USER}"
TARGET_HOME="$(eval echo "~${TARGET_USER}")"
TARGET_UID="$(id -u "$TARGET_USER")"
INSTALL_ROOT="${TARGET_HOME}/.local/share/sunshine-native"
SQUASH_DIR="${INSTALL_ROOT}/squashfs-root"
BIN_DIR="${TARGET_HOME}/.local/bin"
CONF_DIR="${TARGET_HOME}/.config/sunshine"
KMS_BIN="${SQUASH_DIR}/usr/bin/sunshine-kms"

if [ "$TARGET_HOME" = "/home/deck" ]; then
    SL_LINK="/home/deck/.sl"
else
    SL_LINK="/var/tmp/s_lib"
fi

safe_clean() {
    python3 -c 'import os, shutil, sys
for p in sys.argv[1:]:
    if os.path.islink(p) or os.path.isfile(p):
        os.unlink(p)
    elif os.path.isdir(p):
        shutil.rmtree(p)' "$@"
}

if [ "${1:-}" = "--uninstall" ]; then
    echo "[Steam Deck] Uninstalling Sunshine KMS service..."
    sudo systemctl disable --now sunshine.service 2>/dev/null || true
    sudo python3 -c 'import os, sys
for p in sys.argv[1:]:
    if os.path.exists(p): os.unlink(p)' \
        /etc/systemd/system/sunshine.service \
        /etc/udev/rules.d/60-sunshine-uinput.rules
    sudo systemctl daemon-reload
    sudo udevadm control --reload-rules || true
    safe_clean "$INSTALL_ROOT" "$SL_LINK" \
        "${BIN_DIR}/sunshine-kms-wait.sh" \
        "${BIN_DIR}/sunshine-prep-on.sh" \
        "${BIN_DIR}/sunshine-prep-off.sh" \
        "${BIN_DIR}/sunshine-launcher.sh" \
        "${CONF_DIR}/sunshine-desktop.conf"
    echo "Uninstall complete. Pairing/config kept in ${CONF_DIR}."
    exit 0
fi



# --- BEGIN AUTO-UPDATE ---
UPDATE_URL="https://raw.githubusercontent.com/kim-hyunchul/steamdeck-sunshine/main/install-steamdeck-sunshine.sh"

check_self_update() {
    [ "${SKIP_SELF_UPDATE:-0}" = "1" ] && return 0
    local arg
    for arg in "$@"; do
        [ "$arg" = "--no-update" ] && return 0
    done

    local self_path tmp_file norm_file local_hash remote_hash ans
    self_path="$(readlink -f "$0" 2>/dev/null || echo "$0")"
    [ -f "$self_path" ] || return 0

    tmp_file="$(mktemp)"
    if ! curl -fsSL --connect-timeout 5 --max-time 15 "$UPDATE_URL" -o "$tmp_file" 2>/dev/null; then
        safe_clean "$tmp_file"
        return 0
    fi

    if ! head -n 1 "$tmp_file" | grep -q '^#!/usr/bin/env bash' || ! bash -n "$tmp_file" 2>/dev/null; then
        safe_clean "$tmp_file"
        return 0
    fi

    local_hash="$(tr -d '\r' < "$self_path" | sha256sum | awk '{print $1}')"
    remote_hash="$(tr -d '\r' < "$tmp_file" | sha256sum | awk '{print $1}')"

    if [ "$local_hash" = "$remote_hash" ]; then
        echo "[Update] 이미 최신 버전입니다."
        safe_clean "$tmp_file"
        return 0
    fi

    echo "[Update] GitHub에 최신 업데이트가 있습니다."
    if [ -t 0 ]; then
        printf "최신 버전으로 업데이트할까요? (y/N): "
        read -r ans || ans=""
    else
        echo "[Update] 비대화형 환경이므로 업데이트 확인을 건너뜁니다."
        ans="n"
    fi

    case "$ans" in
        y|Y|yes|YES|Yes)
            norm_file="$(mktemp)"
            tr -d '\r' < "$tmp_file" > "$norm_file"
            if [ -w "$self_path" ]; then
                cp -f "$norm_file" "$self_path"
                chmod +x "$self_path"
            else
                sudo cp -f "$norm_file" "$self_path"
                sudo chmod +x "$self_path"
            fi
            safe_clean "$tmp_file" "$norm_file"
            echo "[Update] 업데이트 완료! 최신 스크립트로 다시 실행합니다..."
            exec env SKIP_SELF_UPDATE=1 bash "$self_path" "$@"
            ;;
        *)
            echo "[Update] 업데이트를 건너뛰고 현재 버전으로 진행합니다."
            safe_clean "$tmp_file"
            ;;
    esac
}

check_self_update "$@"
# --- END AUTO-UPDATE ---


echo "=== [Steam Deck] Sunshine KMS + VA-API (H.264) Installer ==="
echo "Target user: ${TARGET_USER} (${TARGET_HOME})"
sudo -v

echo "[1/6] Stopping existing service and creating directories..."
sudo systemctl stop sunshine.service 2>/dev/null || true
mkdir -p "$INSTALL_ROOT" "$BIN_DIR" "$CONF_DIR"

echo "[2/6] Downloading and extracting latest Sunshine AppImage..."
WORK_TMP="$(mktemp -d)"
trap 'safe_clean "$WORK_TMP"' EXIT

APPIMAGE_URL="$(python3 - <<'PYEOF'
import json, urllib.request
req = urllib.request.Request(
    "https://api.github.com/repos/LizardByte/Sunshine/releases/latest",
    headers={"User-Agent": "sunshine-steamdeck-installer"}
)
with urllib.request.urlopen(req, timeout=30) as resp:
    data = json.loads(resp.read().decode("utf-8"))
assets = data.get("assets", [])
url = next((a["browser_download_url"] for a in assets if a.get("name", "").endswith("x86_64.AppImage")), "")
if not url:
    url = next((a["browser_download_url"] for a in assets if a.get("name", "").lower() == "sunshine.appimage"), "")
if not url:
    raise SystemExit("ERROR: x86_64 AppImage URL not found")
print(url)
PYEOF
)"

echo "Download URL: ${APPIMAGE_URL}"
curl -fL --retry 3 -o "${WORK_TMP}/sunshine.AppImage" "$APPIMAGE_URL"
chmod +x "${WORK_TMP}/sunshine.AppImage"
(cd "$WORK_TMP" && ./sunshine.AppImage --appimage-extract >/dev/null)
safe_clean "$SQUASH_DIR"
mv "${WORK_TMP}/squashfs-root" "$SQUASH_DIR"

echo "[3/6] Linking system libva/libdrm and patching sunshine-kms RPATH..."
mkdir -p "${SQUASH_DIR}/usr/lib/_disabled_bundled"
for lib in "${SQUASH_DIR}"/usr/lib/libva*.so* "${SQUASH_DIR}"/usr/lib/libdrm*.so*; do
    [ -e "$lib" ] && mv -f "$lib" "${SQUASH_DIR}/usr/lib/_disabled_bundled/"
done

ln -sfn "${SQUASH_DIR}/usr/lib" "$SL_LINK"
cp -f "${SQUASH_DIR}/usr/bin/sunshine" "$KMS_BIN"
chmod +x "$KMS_BIN"

KMS_BIN="$KMS_BIN" SL_LINK="$SL_LINK" python3 - <<'PYEOF'
import os
p = os.environ["KMS_BIN"]
link = os.environ["SL_LINK"].encode("ascii")
needle = b"$ORIGIN/../lib"
assert len(link) == len(needle), f"Invalid link length: {link}"
raw = open(p, "rb").read()
if needle in raw:
    open(p, "wb").write(raw.replace(needle, link))
    print(f"RPATH patched -> {link.decode()}")
PYEOF

echo "[4/6] Writing helper scripts and sunshine.conf..."
cat <<'EOF' > "${BIN_DIR}/sunshine-kms-wait.sh"
#!/bin/bash
UID_NUM="$(id -u)"
has_wl_sock() {
    local s
    for s in "/run/user/${UID_NUM}"/wayland-*; do
        case "$s" in *.lock|*"*") continue ;; esac
        [ -S "$s" ] && return 0
    done
    return 1
}

has_active_drm() {
    local d
    for d in /sys/class/drm/card*-*; do
        [ -f "$d/status" ] || continue
        [ "$(cat "$d/status" 2>/dev/null)" = "connected" ] || continue
        [ "$(cat "$d/enabled" 2>/dev/null)" = "enabled" ] && return 0
    done
    return 1
}

for i in $(seq 1 45); do
    if ls /dev/dri/card* >/dev/null 2>&1 && [ -e /dev/dri/renderD128 ] && { [ -S "/run/user/${UID_NUM}/pulse/native" ] || [ -S "/run/user/${UID_NUM}/pipewire-0" ]; }; then
        if pgrep -x gamescope-wl >/dev/null 2>&1 && [ -S /tmp/.X11-unix/X0 ] && has_active_drm; then
            sleep 6
            exit 0
        fi
        if pgrep -x kwin_wayland >/dev/null 2>&1 && has_wl_sock; then
            sleep 2
            exit 0
        fi
    fi
    sleep 1
done
exit 0
EOF

cat <<'EOF' > "${BIN_DIR}/sunshine-prep-on.sh"
#!/bin/bash
/usr/bin/xprop -display :0 -root -f GAMESCOPE_COMPOSITE_FORCE 32c -set GAMESCOPE_COMPOSITE_FORCE 1 >/dev/null 2>&1 || true
sleep 0.3
exit 0
EOF

cat <<'EOF' > "${BIN_DIR}/sunshine-prep-off.sh"
#!/usr/bin/env bash
/usr/bin/xprop -display :0 -root -f GAMESCOPE_COMPOSITE_FORCE 32c -set GAMESCOPE_COMPOSITE_FORCE 0 >/dev/null 2>&1 || true
SINK="$(/usr/bin/pactl list short sinks 2>/dev/null | awk '/acp5x.*Speaker/ {print $2; exit}')"
[ -z "$SINK" ] && SINK="alsa_output.pci-0000_04_00.5-platform-acp5x_mach.0.HiFi__Speaker__sink"
/usr/bin/pactl set-default-sink "$SINK" >/dev/null 2>&1 || true
/usr/bin/pactl list short sink-inputs 2>/dev/null | cut -f1 | while read -r i; do
    [ -n "$i" ] && /usr/bin/pactl move-sink-input "$i" "$SINK" >/dev/null 2>&1 || true
done
exit 0
EOF

cat <<'EOF' > "${BIN_DIR}/sunshine-launcher.sh"
#!/usr/bin/env bash
set -u

UID_NUM="$(id -u)"
SQUASH="${HOME}/.local/share/sunshine-native/squashfs-root"
CONF_GAME="${HOME}/.config/sunshine/sunshine.conf"
CONF_DESK="${HOME}/.config/sunshine/sunshine-desktop.conf"

export XDG_RUNTIME_DIR="/run/user/${UID_NUM}"
export PULSE_SERVER="unix:/run/user/${UID_NUM}/pulse/native"
export DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/${UID_NUM}/bus"

CHILD_PID=""
CURRENT_MODE=""

stop_child() {
    if [ -n "$CHILD_PID" ] && kill -0 "$CHILD_PID" 2>/dev/null; then
        kill -TERM "$CHILD_PID" 2>/dev/null || true
        for _ in $(seq 1 20); do
            kill -0 "$CHILD_PID" 2>/dev/null || break
            sleep 0.25
        done
        kill -KILL "$CHILD_PID" 2>/dev/null || true
        wait "$CHILD_PID" 2>/dev/null || true
    fi
    CHILD_PID=""
}

trap 'stop_child; exit 0' TERM INT

find_wayland_sock() {
    local s
    for s in "/run/user/${UID_NUM}"/wayland-*; do
        case "$s" in
            *.lock|*"*") continue ;;
        esac
        if [ -S "$s" ]; then
            basename "$s"
            return 0
        fi
    done
    return 1
}

detect_mode() {
    if pgrep -x kwin_wayland >/dev/null 2>&1 && find_wayland_sock >/dev/null 2>&1; then
        echo "desktop"
    else
        echo "gaming"
    fi
}


has_active_drm() {

    local d

    for d in /sys/class/drm/card*-*; do

        [ -f "$d/status" ] || continue

        if [ "$(cat "$d/status" 2>/dev/null || true)" = "connected" ] && \

           [ "$(cat "$d/enabled" 2>/dev/null || true)" = "enabled" ] && \

           [ "$(cat "$d/dpms" 2>/dev/null || echo On)" = "On" ]; then

            return 0

        fi

    done

    return 1

}



has_kms_cap() {

    local pid="$1" t cap

    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null || return 1

    for t in /proc/"$pid"/task/*; do

        [ -r "$t/comm" ] || continue

        if [ "$(cat "$t/comm" 2>/dev/null || true)" = "drm_worker" ]; then

            cap="$(awk '/^CapPrm:/{print $2; exit}' "$t/status" 2>/dev/null)"

            case "$cap" in

                ""|*[!0-9a-fA-F]*) return 1 ;;

            esac

            [ $(( 0x$cap & 0x200000 )) -ne 0 ] && return 0 || return 1

        fi

    done

    cap="$(awk '/^CapPrm:/{print $2; exit}' "/proc/${pid}/status" 2>/dev/null)"

    case "$cap" in

        ""|*[!0-9a-fA-F]*) return 1 ;;

    esac

    [ $(( 0x$cap & 0x200000 )) -ne 0 ]

}



wait_for_gamescope() {

    local i

    for i in $(seq 1 45); do

        if pgrep -x kwin_wayland >/dev/null 2>&1 && find_wayland_sock >/dev/null 2>&1; then

            return 1

        fi

        if pgrep -x gamescope-wl >/dev/null 2>&1 && [ -S /tmp/.X11-unix/X0 ] && has_active_drm; then

            sleep 5

            return 0

        fi

        sleep 1

    done

    return 0

}


start_mode() {
    local mode="$1"
    cd "$SQUASH" || exit 1
    if [ "$mode" = "desktop" ]; then
        local wl_sock x_disp
        wl_sock="$(find_wayland_sock || echo wayland-0)"
        x_disp=":0"
        for x in /tmp/.X11-unix/X*; do
            [ -S "$x" ] && x_disp=":${x##*/X}" && break
        done
        echo "[sunshine-launcher] Desktop Mode detected -> KWin ScreenCast (${wl_sock})"
        WAYLAND_DISPLAY="$wl_sock" DISPLAY="$x_disp" \
            "$SQUASH/usr/bin/sunshine" "$CONF_DESK" &
    else
        echo "[sunshine-launcher] Waiting for gamescope-wl..."
        if ! wait_for_gamescope; then
            echo "[sunshine-launcher] Switched to Desktop Mode during wait"
            CURRENT_MODE=""
            return 0
        fi
        echo "[sunshine-launcher] Gaming Mode ready -> KMS"
        "$SQUASH/usr/bin/sunshine-kms" "$CONF_GAME" &
    fi
    CHILD_PID=$!
    CURRENT_MODE="$mode"
}


KMS_BAD_COUNT=0

KMS_RESTART_COUNT=0



while true; do

    TARGET_MODE="$(detect_mode)"

    NEED_RESTART=0

    if [ "$TARGET_MODE" != "$CURRENT_MODE" ] || [ -z "$CHILD_PID" ] || ! kill -0 "$CHILD_PID" 2>/dev/null; then

        NEED_RESTART=1

        [ "$TARGET_MODE" != "$CURRENT_MODE" ] && KMS_RESTART_COUNT=0

        KMS_BAD_COUNT=0

    elif [ "$CURRENT_MODE" = "gaming" ]; then

        if has_kms_cap "$CHILD_PID"; then

            KMS_BAD_COUNT=0

            KMS_RESTART_COUNT=0

        else

            KMS_BAD_COUNT=$((KMS_BAD_COUNT + 1))

            if [ "$KMS_BAD_COUNT" -ge 2 ] && [ "$KMS_RESTART_COUNT" -lt 5 ]; then

                KMS_RESTART_COUNT=$((KMS_RESTART_COUNT + 1))

                KMS_BAD_COUNT=0

                echo "[sunshine-launcher] KMS CapPrm missing -> restarting sunshine-kms (${KMS_RESTART_COUNT}/5)"

                NEED_RESTART=1

                sleep 3

            fi

        fi

    fi



    if [ "$NEED_RESTART" -eq 1 ]; then

        stop_child

        sleep 1

        [ "$TARGET_MODE" = "desktop" ] && sleep 1

        start_mode "$TARGET_MODE"

    fi

    sleep 2

done

EOF

chmod +x "${BIN_DIR}/sunshine-kms-wait.sh" "${BIN_DIR}/sunshine-prep-on.sh" "${BIN_DIR}/sunshine-prep-off.sh" "${BIN_DIR}/sunshine-launcher.sh"

[ -f "${CONF_DIR}/sunshine.conf" ] && cp -f "${CONF_DIR}/sunshine.conf" "${CONF_DIR}/sunshine.conf.bak.$(date +%Y%m%d_%H%M%S)"
cat <<EOF > "${CONF_DIR}/sunshine.conf"
encoder = vaapi
capture = kms
hevc_mode = 1
av1_mode = 1
adapter_name = /dev/dri/renderD128
upnp = disabled
min_log_level = info
system_tray = disabled
global_prep_cmd = [{"do": "${BIN_DIR}/sunshine-prep-on.sh", "undo": "${BIN_DIR}/sunshine-prep-off.sh"}]
EOF

cat <<'EOF' > "${CONF_DIR}/sunshine-desktop.conf"
capture = kwin
encoder = vaapi
hevc_mode = 1
av1_mode = 1
adapter_name = /dev/dri/renderD128
upnp = disabled
min_log_level = info
system_tray = disabled
EOF

if [ "$(id -u)" -eq 0 ]; then
    chown -R "${TARGET_USER}:${TARGET_USER}" "$INSTALL_ROOT" "$BIN_DIR" "$CONF_DIR"
    chown -h "${TARGET_USER}:${TARGET_USER}" "$SL_LINK" 2>/dev/null || true
fi

echo "[5/6] Applying setcap, uinput udev rule, and systemd service..."
sudo setcap cap_sys_admin,cap_sys_nice=p "$KMS_BIN"
sudo usermod -aG input,video,render "$TARGET_USER" 2>/dev/null || true

cat <<'EOF' | sudo tee /etc/udev/rules.d/60-sunshine-uinput.rules >/dev/null
KERNEL=="uinput", SUBSYSTEM=="misc", TAG+="uaccess", OPTIONS+="static_node=uinput", MODE="0660", GROUP="input"
EOF
sudo udevadm control --reload-rules || true
sudo udevadm trigger /dev/uinput 2>/dev/null || true

cat <<EOF | sudo tee /etc/systemd/system/sunshine.service >/dev/null
[Unit]
Description=Sunshine Streaming Server (Steam Deck KMS)
After=multi-user.target network.target

[Service]
Type=simple
User=${TARGET_USER}
Group=${TARGET_USER}
SupplementaryGroups=input video render
Environment=HOME=${TARGET_HOME}
Environment=XDG_RUNTIME_DIR=/run/user/${TARGET_UID}
Environment=PULSE_SERVER=unix:/run/user/${TARGET_UID}/pulse/native
WorkingDirectory=${SQUASH_DIR}
ExecStartPre=${BIN_DIR}/sunshine-kms-wait.sh
ExecStart=${BIN_DIR}/sunshine-launcher.sh
Restart=on-failure
RestartSec=5

[Install]
WantedBy=graphical.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable --now sunshine.service

echo "[6/6] Verifying service..."
sleep 3
systemctl is-active sunshine.service
PID="$({ pgrep -x sunshine-kms; pgrep -x sunshine; } | head -n 1 || true)"
if [ -n "$PID" ]; then
    for t in /proc/"$PID"/task/*; do
        if [ "$(cat "$t/comm" 2>/dev/null || true)" = "drm_worker" ]; then
            echo "drm_worker: $(grep '^CapPrm:' "$t/status" 2>/dev/null)"
        fi
    done
    journalctl _PID="$PID" --no-pager | grep -E "Found H.264 encoder|Configuration UI" | tail -n 5 || true
fi
IP_ADDR="$(ip -4 -o addr show scope global 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -n 1)"
echo "=== DONE: https://${IP_ADDR:-localhost}:47990 ==="