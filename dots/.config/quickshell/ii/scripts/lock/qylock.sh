#!/usr/bin/env bash
set -euo pipefail

# Qylock SDDM manager for ii-p3drovfx: syncs Darkkal44/qylock presets into
# ~/.local/share/qylock and installs SDDM login themes + enables sddm.service
# (replacing greetd/plasmalogin) when run as root via pkexec.
# Does not alter the in-session lockscreen.

QYLOCK_URL="${QYLOCK_URL:-https://github.com/Darkkal44/qylock.git}"
DEFAULT_PRESET="${QYLOCK_DEFAULT_PRESET:-material-you-dark}"
SDDM_THEMES_DIR="${SDDM_THEMES_DIR:-/usr/share/sddm/themes}"
SDDM_CONF_DIR="${SDDM_CONF_DIR:-/etc/sddm.conf.d}"
SDDM_QYLOCK_CONF="$SDDM_CONF_DIR/99-qylock.conf"
SDDM_THEME_CONF="$SDDM_CONF_DIR/theme.conf"
SDDM_LEGACY_CONF="$SDDM_CONF_DIR/99-ii-material-sddm.conf"
SDDM_MAIN_CONF="${SDDM_MAIN_CONF:-/etc/sddm.conf}"

# When invoked via pkexec as root, resolve the caller's HOME rather than /root.
resolve_target_user() {
    local candidate="${1:-}"
    if [[ -z "$candidate" || "$candidate" == "root" ]]; then
        if [[ -n "${PKEXEC_UID:-}" ]]; then
            candidate="$(id -nu "$PKEXEC_UID" 2>/dev/null || true)"
        elif [[ -n "${SUDO_USER:-}" && "${SUDO_USER}" != "root" ]]; then
            candidate="$SUDO_USER"
        else
            candidate="$(logname 2>/dev/null || true)"
        fi
    fi
    if [[ -z "$candidate" || "$candidate" == "root" ]]; then
        candidate="${USER:-}"
    fi
    [[ -n "$candidate" && "$candidate" != "root" ]] || return 1
    printf '%s\n' "$candidate"
}

init_user_paths() {
    local target_home="$HOME"
    if ((EUID == 0)); then
        local u
        u="$(resolve_target_user "${1:-}")" || {
            echo "Could not determine target user home." >&2
            exit 1
        }
        target_home="$(getent passwd "$u" | cut -d: -f6)"
        [[ -n "$target_home" && -d "$target_home" ]] || {
            echo "Invalid home directory for user '$u'." >&2
            exit 1
        }
        QYLOCK_REPO="$target_home/.local/share/qylock"
    fi
    QYLOCK_REPO="${QYLOCK_REPO:-$target_home/.local/share/qylock}"
}

validate_preset_name() {
    local preset="${1:-}"
    [[ -n "$preset" ]] || return 1
    [[ "$preset" =~ ^[A-Za-z0-9_/-]+$ ]] || return 1
    [[ "$preset" != /* && "$preset" != */ && "$preset" != *".."* ]] || return 1
    [[ -f "$QYLOCK_REPO/themes/$preset/Main.qml" ]] || return 1
}

sddm_install_name() {
    local preset="$1"
    if [[ "$preset" == clockwork/* ]]; then
        printf '%s\n' "${preset#clockwork/}"
    else
        printf '%s\n' "${preset##*/}"
    fi
}

list_presets() {
    [[ -d "$QYLOCK_REPO/themes" ]] || return 0
    local d sub
    {
        for d in "$QYLOCK_REPO/themes"/*; do
            [[ -d "$d" ]] || continue
            if [[ -f "$d/Main.qml" ]]; then
                basename "$d"
            else
                for sub in "$d"/*; do
                    [[ -d "$sub" && -f "$sub/Main.qml" ]] || continue
                    printf '%s/%s\n' "$(basename "$d")" "$(basename "$sub")"
                done
            fi
        done
    } | LC_ALL=C sort -u
}

current_sddm_preset() {
    local f line raw=""
    for f in "$SDDM_QYLOCK_CONF" "$SDDM_THEME_CONF" "$SDDM_LEGACY_CONF" "$SDDM_MAIN_CONF"; do
        [[ -f "$f" ]] || continue
        line="$(sed -n '/^\[Theme\]/,/^\[/p' "$f" 2>/dev/null | grep -E '^[[:space:]]*Current[[:space:]]*=' | tail -n 1 || true)"
        if [[ -n "$line" ]]; then
            raw="$(printf '%s' "${line#*=}" | tr -d '[:space:]')"
        fi
    done
    if [[ -n "$raw" && -f "$QYLOCK_REPO/themes/clockwork/$raw/Main.qml" ]]; then
        printf 'clockwork/%s\n' "$raw"
    else
        printf '%s\n' "$raw"
    fi
}

cmd_sync_repo() {
    local quiet=false
    [[ "${1:-}" == "--quiet" ]] && quiet=true
    init_user_paths

    mkdir -p "$(dirname "$QYLOCK_REPO")"
    if [[ -d "$QYLOCK_REPO/.git" ]]; then
        if ! git -C "$QYLOCK_REPO" pull --ff-only >/dev/null 2>&1; then
            [[ "$quiet" == true ]] || echo "qylock: offline or local changes in $QYLOCK_REPO; keeping current copy." >&2
        fi
    elif [[ ! -d "$QYLOCK_REPO/themes" ]]; then
        rm -rf "$QYLOCK_REPO"
        git clone --depth 1 "$QYLOCK_URL" "$QYLOCK_REPO"
    fi
}

cmd_list() {
    init_user_paths
    list_presets
}

cmd_pick_interactive() {
    local current="${1:-}"
    init_user_paths
    [[ -d "$QYLOCK_REPO/themes" ]] || cmd_sync_repo --quiet

    if [[ -z "$current" ]]; then
        current="$(current_sddm_preset)"
    fi
    validate_preset_name "$current" || current="$DEFAULT_PRESET"

    mapfile -t presets < <(list_presets)
    ((${#presets[@]} > 0)) || {
        echo "No Qylock presets found in $QYLOCK_REPO/themes" >&2
        return 1
    }

    local -a ordered=("$current")
    local p
    for p in "${presets[@]}"; do
        [[ "$p" == "$current" ]] && continue
        ordered+=("$p")
    done

    local chosen=""
    if command -v fzf >/dev/null 2>&1 && [[ -r /dev/tty && -w /dev/tty ]]; then
        chosen="$(printf '%s\n' "${ordered[@]}" | fzf \
            --prompt="Select Qylock SDDM preset: " \
            --header="Enter selects highlighted preset (default: $current)" \
            --height=18 --reverse --border </dev/tty 2>/dev/tty || true)"
    elif [[ -r /dev/tty && -w /dev/tty ]]; then
        local i
        {
            echo ""
            echo "Available Qylock SDDM presets:"
            for i in "${!ordered[@]}"; do
                if ((i == 0)); then
                    printf '  %2d) %s [default]\n' "$((i + 1))" "${ordered[$i]}"
                else
                    printf '  %2d) %s\n' "$((i + 1))" "${ordered[$i]}"
                fi
            done
            printf 'Select SDDM preset [1-%d, Enter=%s]: ' "${#ordered[@]}" "$current"
        } >/dev/tty
        local sel=""
        IFS= read -r sel </dev/tty || sel=""
        if [[ "$sel" =~ ^[0-9]+$ ]] && ((sel >= 1 && sel <= ${#ordered[@]})); then
            chosen="${ordered[$((sel - 1))]}"
        fi
    fi

    [[ -n "$chosen" ]] || chosen="$current"
    validate_preset_name "$chosen" || chosen="$DEFAULT_PRESET"
    printf '%s\n' "$chosen"
}

ensure_sddm_packages() {
    if command -v pacman >/dev/null 2>&1; then
        local -a wanted=(
            sddm
            qt6-declarative
            qt6-5compat
            qt6-svg
            qt6-multimedia
            qt6-multimedia-ffmpeg
            gst-plugins-base
            gst-plugins-good
            gst-plugins-bad
            gst-plugins-ugly
        )
        local -a missing=()
        local pkg
        for pkg in "${wanted[@]}"; do
            pacman -Q "$pkg" >/dev/null 2>&1 || missing+=("$pkg")
        done
        if ((${#missing[@]} > 0)); then
            pacman -S --needed --noconfirm "${missing[@]}"
        fi
    fi
}

cmd_install_sddm() {
    local preset="${1:-}"
    local target_user="${2:-}"
    if ((EUID != 0)); then
        echo "install-sddm must run as root (via pkexec)." >&2
        exit 1
    fi

    target_user="$(resolve_target_user "$target_user")" || {
        echo "Could not determine target user." >&2
        exit 1
    }
    init_user_paths "$target_user"

    [[ -n "$preset" ]] || preset="$DEFAULT_PRESET"
    if ! validate_preset_name "$preset"; then
        echo "Invalid or missing Qylock preset '$preset' in $QYLOCK_REPO/themes" >&2
        exit 1
    fi

    local install_name
    install_name="$(sddm_install_name "$preset")"
    local src_dir="$QYLOCK_REPO/themes/$preset"
    local dst_dir="$SDDM_THEMES_DIR/$install_name"

    ensure_sddm_packages

    mkdir -p "$SDDM_THEMES_DIR" "$SDDM_CONF_DIR"
    rm -rf "$dst_dir"
    cp -r "$src_dir" "$dst_dir"
    chown -R root:root "$dst_dir"
    chmod -R a+rX "$dst_dir"

    rm -f "$SDDM_LEGACY_CONF"

    cat > "$SDDM_THEME_CONF" <<EOF
[Theme]
Current=$install_name
EOF

    cat > "$SDDM_QYLOCK_CONF" <<EOF
[General]
InputMethod=
GreeterEnvironment=QT_WAYLAND_SHELL_INTEGRATION=layer-shell,QML_XHR_ALLOW_FILE_READ=1

[Theme]
Current=$install_name
EOF

    if [[ -f "$SDDM_MAIN_CONF" ]] && sed -n '/^\[Theme\]/,/^\[/p' "$SDDM_MAIN_CONF" | grep -q '^[[:space:]]*Current[[:space:]]*='; then
        sed -i "/^\[Theme\]/,/^\[/ s|^[[:space:]]*Current[[:space:]]*=.*|Current=$install_name|" "$SDDM_MAIN_CONF"
    fi

    systemctl disable greetd.service >/dev/null 2>&1 || true
    systemctl disable plasmalogin.service >/dev/null 2>&1 || true
    systemctl enable sddm.service
}

cmd_status() {
    init_user_paths
    local active_dm="unknown"
    local dm_unit="/etc/systemd/system/display-manager.service"
    if [[ -L "$dm_unit" ]]; then
        active_dm="$(basename "$(readlink -f "$dm_unit")" .service)"
    elif systemctl is-enabled --quiet sddm.service 2>/dev/null; then
        active_dm="sddm"
    elif systemctl is-enabled --quiet greetd.service 2>/dev/null; then
        active_dm="greetd"
    fi

    local sddm_preset=""
    local f
    for f in "$SDDM_QYLOCK_CONF" "$SDDM_THEME_CONF" "$SDDM_LEGACY_CONF" "$SDDM_MAIN_CONF"; do
        [[ -f "$f" ]] || continue
        local line
        line="$(sed -n '/^\[Theme\]/,/^\[/p' "$f" 2>/dev/null | grep -E '^[[:space:]]*Current[[:space:]]*=' | tail -n 1 || true)"
        if [[ -n "$line" ]]; then
            sddm_preset="$(printf '%s' "${line#*=}" | tr -d '[:space:]')"
        fi
    done

    local repo_ready=false
    [[ -d "$QYLOCK_REPO/themes" ]] && repo_ready=true

    python3 - "$active_dm" "$repo_ready" "$sddm_preset" \
        "$SDDM_THEMES_DIR" "$SDDM_LEGACY_CONF" "$SDDM_QYLOCK_CONF" "$QYLOCK_REPO" <<'PYEOF'
import json
import sys
from pathlib import Path

active_dm, repo_ready, sddm_preset, sddm_dir, legacy_conf, qylock_conf, repo_dir = sys.argv[1:8]
presets = []
themes_root = Path(repo_dir) / "themes"
if themes_root.is_dir():
    found = set()
    for d in themes_root.iterdir():
        if not d.is_dir():
            continue
        if (d / "Main.qml").is_file():
            found.add(d.name)
        else:
            for sub in d.iterdir():
                if sub.is_dir() and (sub / "Main.qml").is_file():
                    found.add(f"{d.name}/{sub.name}")
    presets = sorted(found)

preset_install_names = {p.split("/", 1)[1] if p.startswith("clockwork/") else p: p for p in presets}
sddm_theme_exists = bool(sddm_preset) and (Path(sddm_dir) / sddm_preset / "Main.qml").is_file()
sddm_is_qylock = (
    active_dm == "sddm"
    and sddm_theme_exists
    and sddm_preset in preset_install_names
    and not Path(legacy_conf).exists()
    and Path(qylock_conf).is_file()
)
sddm_display_preset = preset_install_names.get(sddm_preset, sddm_preset)


def read_description(theme_dir: Path) -> str:
    meta = theme_dir / "metadata.desktop"
    if not meta.is_file():
        return ""
    for line in meta.read_text(encoding="utf-8", errors="ignore").splitlines():
        if line.startswith("Description="):
            return line.split("=", 1)[1].strip()
    return ""


def find_preview(theme_dir: Path) -> str:
    for name in ("preview.jpg", "preview.png", "thumbnail.jpg", "thumbnail.png"):
        candidate = theme_dir / name
        if candidate.is_file():
            return str(candidate)
    return ""


preset_details = []
video_suffixes = {".mp4", ".webm", ".mkv", ".mov"}
font_suffixes = {".ttf", ".otf"}
for p in presets:
    theme_dir = themes_root / p
    files = [f for f in theme_dir.rglob("*") if f.is_file()] if theme_dir.is_dir() else []
    preset_details.append({
        "id": p,
        "label": p.split("/", 1)[1] if "/" in p else p,
        "group": p.split("/", 1)[0] if "/" in p else "themes",
        "preview": find_preview(theme_dir),
        "isVideo": any(f.suffix.lower() in video_suffixes for f in files),
        "hasFont": any(f.suffix.lower() in font_suffixes for f in files),
        "description": read_description(theme_dir),
    })

print(json.dumps({
    "activeDm": active_dm,
    "repoReady": repo_ready == "true",
    "sddmPreset": sddm_display_preset,
    "sddmQylockActive": sddm_is_qylock,
    "presets": presets,
    "presetDetails": preset_details,
}))
PYEOF
}

usage() {
    cat <<'EOF'
Usage: qylock.sh <command> [args]
  sync-repo [--quiet]             Clone/pull Darkkal44/qylock presets into ~/.local/share/qylock
  list                            Print available Qylock SDDM preset IDs
  install-sddm <preset> [user]    Install SDDM theme & switch DM to sddm (run as root via pkexec)
  pick-interactive [default]      Prompt user for a Qylock SDDM preset (fzf or menu)
  --status | status               Print live JSON status
EOF
}

case "${1:-}" in
    sync-repo) shift; cmd_sync_repo "$@" ;;
    list) shift; cmd_list "$@" ;;
    install-sddm) shift; cmd_install_sddm "$@" ;;
    pick-interactive) shift; cmd_pick_interactive "$@" ;;
    status | --status) shift; cmd_status "$@" ;;
    "" | -h | --help | help) usage ;;
    *)
        echo "Unknown command: $1" >&2
        usage >&2
        exit 2
        ;;
esac
