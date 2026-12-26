#!/usr/bin/env bash
# dotctl installer
#
# Symlinks the scripts in stage/ to /usr/local/bin (+ user VPN scripts to
# ~/.local/bin), copies configs to ~/.config/, drops the keybind + hypr
# color snippets alongside your hyprland config, and installs optional
# wallpapers. Nothing in this script touches hyprland.conf itself - the
# post-install block tells you which one-liners to add manually.

set -euo pipefail

# ── Paths ────────────────────────────────────────────────────────────────────

REPO="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
STAGE="$REPO/stage"

CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
SYS_BIN="/usr/local/bin"
SYS_MAN="/usr/local/share/man/man1"

# ── Output helpers ───────────────────────────────────────────────────────────

if [[ -t 1 ]]; then
  BOLD=$'\e[1m'; DIM=$'\e[2m'; RED=$'\e[31m'; GRN=$'\e[32m'; YLW=$'\e[33m'
  CYN=$'\e[36m'; RST=$'\e[0m'
else
  BOLD=''; DIM=''; RED=''; GRN=''; YLW=''; CYN=''; RST=''
fi

info()  { printf '%s[dotctl]%s %s\n' "$CYN" "$RST" "$*"; }
warn()  { printf '%s[dotctl]%s %s\n' "$YLW" "$RST" "$*" >&2; }
err()   { printf '%s[dotctl]%s %s\n' "$RED" "$RST" "$*" >&2; }
ok()    { printf '  %s✓%s %s\n' "$GRN" "$RST" "$*"; }
skip()  { printf '  %s·%s %s\n' "$DIM" "$RST" "$*"; }
die()   { err "$*"; exit 1; }

confirm() {
  local prompt="${1:-Continue?}" default="${2:-n}" reply hint='[y/N]'
  [[ "$default" == "y" ]] && hint='[Y/n]'
  read -r -p "$prompt $hint " reply || true
  reply="${reply:-$default}"
  [[ "$reply" =~ ^[Yy] ]]
}

# ── Banner ───────────────────────────────────────────────────────────────────

cat <<BANNER
${BOLD}dotctl installer${RST}
   ${DIM}repo:${RST} $REPO

This script will:
  1. Verify hyprland + hyprpaper are installed (hard requirement)
  2. Optionally install runtime packages (waybar, cava, kitty, mako, wofi,
     lm-sensors, libnotify, pavucontrol, …)
  3. Symlink ${BOLD}$SYS_BIN/${RST}{dotctl, keybinds} → repo (every other module -
     launcher, power, audio-*, cputemp, gputemp, ws-cycle - runs through
     dotctl and is not symlinked)
  4. Optionally symlink ${BOLD}$SYS_BIN/${RST}{vpnctl, vpn-status-indicator} → repo
  4a. Optionally enable the ${BOLD}GPU temp + VRAM modules${RST} (skip on machines with
      no readable GPU sensor - run as \`dotctl gputemp\` / \`dotctl vram\`; on a
      Raspberry Pi they report SoC die temp and V3D busy%)
  4b. Optionally enable the ${BOLD}battery module${RST} (laptop charge % in waybar,
      to the right of audio - native waybar module, no binary to symlink)
      (per-module fine-tuning - power/launcher buttons etc. - lives in the
      \`dotctl configure\` wizard, not here)
  5. Copy ${BOLD}~/.config/${RST}{cava, kitty, mako, wofi, waybar} from repo config dirs
     (conflicting files are renamed to ${BOLD}<file>.bak-<timestamp>${RST} in place;
     user-added files and untouched files are left alone - no whole-directory
     backups)
  6. Install bundled Nerd Fonts (MesloLGS NF, Phoenix) to ~/.local/share/fonts/
  7. Copy ${BOLD}~/.config/dotctl/cycle/${RST} (wallpaper cycle scripts + template)
  8. Copy ${BOLD}~/.config/hypr/${RST}{dotctl-keybinds, dotctl-colors} snippets
     in your hyprland config's format, .conf or .lua (you wire them yourself
     with one-line source= / dofile() directives)
  9. Copy the man page to $SYS_MAN/dotctl.1.gz
 10. Copy wallpapers to ~/Pictures/dotctl/wallpapers/ (~61 MB, required for
     dotctl configure to find at least one theme)

${DIM}sudo is requested once for the system steps (3, 4, 9). Everything else runs as you.${RST}

BANNER

confirm "Proceed?" n || die "aborted"

# ── Prerequisites ────────────────────────────────────────────────────────────

info "Checking prerequisites…"
MISSING=()
for bin in hyprland hyprpaper; do
  if command -v "$bin" >/dev/null 2>&1; then
    ok "$bin found"
  else
    MISSING+=("$bin")
    err "$bin not found"
  fi
done
if (( ${#MISSING[@]} > 0 )); then
  err "Install ${MISSING[*]} first, then re-run this script."
  exit 1
fi

# ── OS / package manager detection ───────────────────────────────────────────

detect_os_and_pkg() {
  OS="$(uname -s)"
  case "$OS" in
    Linux)
      if [[ -f /etc/os-release ]]; then
        # shellcheck disable=SC1091
        . /etc/os-release
        DISTRO_ID="${ID:-linux}"
      else
        DISTRO_ID="linux"
      fi

      case "$DISTRO_ID" in
        gentoo)
          PKG_MANAGER="emerge"
          INSTALL_CMD=(sudo emerge --ask=n --quiet-build --noreplace)
          UPDATE_CMD=(sudo emerge --sync)
          ;;
        arch|cachyos|endeavouros|manjaro|artix)
          PKG_MANAGER="pacman"
          INSTALL_CMD=(sudo pacman -S --noconfirm --needed)
          UPDATE_CMD=(sudo pacman -Sy)
          ;;
        debian|ubuntu|linuxmint|pop)
          PKG_MANAGER="apt"
          INSTALL_CMD=(sudo apt install -y)
          UPDATE_CMD=(sudo apt update)
          ;;
        fedora|nobara)
          PKG_MANAGER="dnf"
          INSTALL_CMD=(sudo dnf install -y)
          UPDATE_CMD=(sudo dnf check-update)
          ;;
        opensuse*|suse*|sles)
          PKG_MANAGER="zypper"
          INSTALL_CMD=(sudo zypper install -y)
          UPDATE_CMD=(sudo zypper refresh)
          ;;
        void)
          PKG_MANAGER="xbps"
          INSTALL_CMD=(sudo xbps-install -Sy)
          UPDATE_CMD=(sudo xbps-install -Sy)
          ;;
        nixos)
          PKG_MANAGER="nix"
          INSTALL_CMD=(echo "[nixos] please add to configuration.nix:")
          UPDATE_CMD=()
          ;;
        slackware)
          PKG_MANAGER="slackpkg"
          INSTALL_CMD=(sudo slackpkg install)
          UPDATE_CMD=(sudo slackpkg update)
          ;;
        *)
          PKG_MANAGER="unknown"
          INSTALL_CMD=()
          UPDATE_CMD=()
          ;;
      esac
      ;;
    *)
      PKG_MANAGER="unknown"
      INSTALL_CMD=()
      UPDATE_CMD=()
      DISTRO_ID="$OS"
      ;;
  esac
  info "OS: $OS  |  distro: $DISTRO_ID  |  pkg manager: $PKG_MANAGER"
}

detect_os_and_pkg

# ── Runtime package names per distro ────────────────────────────────────────

pkg_name() {
  # $1 = canonical name; returns distro-specific package name on stdout.
  local canonical="$1"
  case "$PKG_MANAGER" in
    emerge)
      case "$canonical" in
        waybar)           printf 'gui-apps/waybar\n' ;;
        cava)             printf 'media-sound/cava\n' ;;
        kitty)            printf 'x11-terms/kitty\n' ;;
        mako)             printf 'gui-apps/mako\n' ;;
        wofi)             printf 'gui-apps/wofi\n' ;;
        inotify-tools)    printf 'sys-fs/inotify-tools\n' ;;
        jq)               printf 'app-misc/jq\n' ;;
        wl-clipboard)     printf 'gui-apps/wl-clipboard\n' ;;
        lm-sensors)       printf 'sys-apps/lm-sensors\n' ;;
        libnotify)        printf 'x11-libs/libnotify\n' ;;
        pavucontrol)      printf 'media-sound/pavucontrol\n' ;;
        noto-fonts-emoji)    printf 'media-fonts/noto-emoji\n' ;;
        nerd-fonts-symbols)  printf 'media-fonts/nerdfonts\n' ;;
      esac
      ;;
    pacman)
      case "$canonical" in
        lm-sensors)         printf 'lm_sensors\n' ;;
        nerd-fonts-symbols) printf 'ttf-nerd-fonts-symbols\n' ;;
        *)                  printf '%s\n' "$canonical" ;;
      esac
      ;;
    apt|dnf|zypper|xbps|slackpkg)
      printf '%s\n' "$canonical"
      ;;
    *)
      printf '%s\n' "$canonical"
      ;;
  esac
}

# Canonical → check whether the package is already present.
# Returns 0 (true) if installed, 1 (false) if missing.
pkg_installed() {
  case "$1" in
    # Font packages: test via fontconfig instead of command -v
    noto-fonts-emoji)     fc-list : family | grep -qi 'Noto Color Emoji' ;;
    nerd-fonts-symbols)   fc-list : family | grep -qi 'Symbols Nerd Font' ;;
    # pavucontrol: accept pavucontrol-qt as an equivalent alternative
    pavucontrol)          command -v pavucontrol >/dev/null 2>&1 ||
                          command -v pavucontrol-qt >/dev/null 2>&1 ;;
    # Everything else: look for the binary it provides
    *) local bin
       bin="$(pkg_binary "$1")"
       [[ -n "$bin" ]] && command -v "$bin" >/dev/null 2>&1 ;;
  esac
}

# Canonical → binary the package provides (for already-installed detection)
pkg_binary() {
  case "$1" in
    waybar)        printf 'waybar\n' ;;
    cava)          printf 'cava\n' ;;
    kitty)         printf 'kitty\n' ;;
    mako)          printf 'mako\n' ;;
    wofi)          printf 'wofi\n' ;;
    inotify-tools) printf 'inotifywait\n' ;;
    jq)            printf 'jq\n' ;;
    wl-clipboard)  printf 'wl-copy\n' ;;
    lm-sensors)    printf 'sensors\n' ;;
    libnotify)     printf 'notify-send\n' ;;
    pavucontrol)   printf 'pavucontrol\n' ;;
  esac
}

PKG_CANONICAL=( waybar cava kitty mako wofi inotify-tools jq wl-clipboard lm-sensors libnotify pavucontrol noto-fonts-emoji nerd-fonts-symbols )

# ── Gate: install packages ──────────────────────────────────────────────────

if confirm "Update package manager and install runtime deps?" n; then
  if (( ${#UPDATE_CMD[@]} > 0 )); then
    info "Updating package manager…"
    "${UPDATE_CMD[@]}" || warn "update failed; continuing"
  fi

  TO_INSTALL=()
  for canonical in "${PKG_CANONICAL[@]}"; do
    if pkg_installed "$canonical"; then
      skip "$canonical already installed"
    else
      TO_INSTALL+=( "$(pkg_name "$canonical")" )
    fi
  done

  if (( ${#TO_INSTALL[@]} == 0 )); then
    ok "all runtime deps already present"
  elif [[ "$PKG_MANAGER" == "unknown" ]]; then
    warn "Unknown package manager - please install these manually:"
    printf '  - %s\n' "${PKG_CANONICAL[@]}"
  else
    info "Installing: ${TO_INSTALL[*]}"
    "${INSTALL_CMD[@]}" "${TO_INSTALL[@]}" || warn "some packages failed - review output above"
  fi
else
  skip "package install skipped"
fi

# ── Gate: VPN module (opt-in) ───────────────────────────────────────────────

WANT_VPN=0
if confirm "Install the optional VPN module (vpnctl + vpn-status-indicator)?" n; then
  WANT_VPN=1
fi

# ── Gate: GPU temp module (opt-in) ──────────────────────────────────────────
# gputemp reads from nvidia-smi / lm-sensors / hwmon, or the shared SoC sensor
# on a Raspberry Pi (v3d). Machines whose integrated graphics expose no temp
# sensor at all can skip the symlink - the waybar module block stays authored
# and is a no-op until the binary is restored on PATH.

WANT_GPU=0
if confirm "Install the optional GPU temp module (gputemp - skip if no GPU sensor is readable)?" y; then
  WANT_GPU=1
fi

# ── Gate: battery module (opt-in) ───────────────────────────────────────────
# Native waybar `battery` module - shows charge % to the right of audio. No
# binary to symlink; this only decides whether the /* BATTERY */ block stays
# in the copied waybar configs. Meant for laptops - default yes only when a
# system battery is present under /sys/class/power_supply. Matched by type, not
# name (BAT0, macsmc-battery, ...); scope=Device is a peripheral's battery.
# Keep in step with waybar_battery_available in stage/dotctl.

has_system_battery() {
  local d
  for d in /sys/class/power_supply/*; do
    [[ -r "$d/type" && $(<"$d/type") == Battery ]] || continue
    [[ -r "$d/scope" && $(<"$d/scope") == Device ]] && continue
    return 0
  done
  return 1
}

WANT_BATTERY=0
_bat_default=n
has_system_battery && _bat_default=y
if confirm "Install the optional battery module (laptop charge % in waybar)?" "$_bat_default"; then
  WANT_BATTERY=1
fi

# Note: the power / launcher buttons (and other per-module fine-tuning) are
# NOT gated here - their markers stay in the copied configs and the
# `dotctl configure` wizard / `dotctl set` flags own those toggles.

# ── Sudo tick ───────────────────────────────────────────────────────────────

if [[ $EUID -ne 0 ]]; then
  info "Requesting sudo for system-level steps…"
  sudo -v || die "sudo required for symlinks in $SYS_BIN and man page install"
  SUDO=sudo
  # keep alive in the background for the duration of the script
  ( while true; do sleep 50; sudo -n -v 2>/dev/null || exit; done ) &
  SUDO_KEEPALIVE_PID=$!
  trap 'kill "$SUDO_KEEPALIVE_PID" 2>/dev/null || true' EXIT
else
  SUDO=""
fi

# ── System symlinks - /usr/local/bin ────────────────────────────────────────

info "Installing system binaries to $SYS_BIN/ (symlinks → repo)…"

sys_link() {
  local target="$1" link="$2"
  [[ -e "$target" ]] || { warn "missing: $target"; return 1; }
  # Guarantee the symlink target is executable. Exec bits can be lost via
  # zip extraction, FAT filesystems, or `git config core.fileMode false`,
  # and a non-exec target would make the symlink silently useless.
  [[ -f "$target" && ! -x "$target" ]] && chmod +x "$target"
  $SUDO ln -sf "$target" "$link"
  ok "$link → $target"
}

sys_link "$STAGE/dotctl" "$SYS_BIN/dotctl"

# Module scripts - everything in stage/modules/ except the dotctl-dispatched
# set (run as `dotctl <name>`, never on PATH) and the VPN pair and gputemp,
# which each gate on their own opt-in prompts.
for m in "$STAGE"/modules/*; do
  name="$(basename "$m")"
  case "$name" in
    launcher|audio-output|audio-output-menu|audio-output-status|audio-hotplug-watch|cputemp|gputemp|thermal-sep|ws-cycle|power)
      # Older installs symlinked these onto PATH; remove ours so the
      # standalone names stop resolving. Foreign files are left alone.
      # (WANT_GPU no longer gates a gputemp symlink - it only controls
      # whether the waybar GPU block is stripped below.)
      if [[ -L "$SYS_BIN/$name" && "$(readlink -f "$SYS_BIN/$name")" == "$STAGE"/* ]]; then
        $SUDO rm -f "$SYS_BIN/$name"
        skip "$name (removed stale symlink - now runs as \`dotctl $name\`)"
      else
        skip "$name (runs as \`dotctl $name\`)"
      fi
      continue
      ;;
    vpnctl|vpn-status-indicator)
      (( WANT_VPN == 1 )) || { skip "$name (vpn module opted out)"; continue; }
      ;;
  esac
  [[ -f "$m" ]] || continue
  sys_link "$m" "$SYS_BIN/$name"
done

# ── Man page ────────────────────────────────────────────────────────────────

if [[ -f "$STAGE/dotctl.1" ]]; then
  info "Installing man page…"
  TMP_MAN="$(mktemp)"
  gzip -c "$STAGE/dotctl.1" > "$TMP_MAN"
  # Older installers (and hand-installs) dropped an uncompressed dotctl.1
  # next to the .gz. Remove it so `man` doesn't keep serving the stale copy.
  if [[ -e "$SYS_MAN/dotctl.1" ]]; then
    $SUDO rm -f "$SYS_MAN/dotctl.1"
    skip "removed stale $SYS_MAN/dotctl.1 (uncompressed)"
  fi
  $SUDO install -Dm644 "$TMP_MAN" "$SYS_MAN/dotctl.1.gz"
  rm -f "$TMP_MAN"
  $SUDO mandb -q "$SYS_MAN/.." 2>/dev/null || true
  ok "$SYS_MAN/dotctl.1.gz"
else
  warn "dotctl.1 not found in stage/ - skipping man page"
fi

# ── User installs (no sudo) ─────────────────────────────────────────────────

info "Installing user configs to $CONFIG_HOME/…"

# Shared timestamp so every backup from one install run sorts together.
BACKUP_TS="$(date +%Y%m%d-%H%M%S)"

# A reinstall is any run where the user already has a dotctl state file -
# meaning these config paths are already owned by dotctl, not the user's
# pre-dotctl setup. Used to suppress .bak creation on reinstall (dotctl
# apply rewrites these files anyway, and per-reinstall .bak files just
# pile up).
IS_REINSTALL=0
[[ -f "$CONFIG_HOME/dotctl/config" ]] && IS_REINSTALL=1

# Element config dirs - copy (not symlink). On the FIRST install, back up
# any pre-existing user files that diverge from the shipped copy (so we
# don't silently overwrite a hand-curated config). On REINSTALL, just
# overwrite - dotctl owns these paths, the state file carries the user's
# actual preferences, and `dotctl apply` regenerates the files anyway.
# Files the user added that aren't in the repo source are always preserved.
copy_config() {
  local src="$1" dest="$2"
  [[ -d "$src" ]] || { warn "missing: $src"; return 1; }
  mkdir -p "$dest"
  local f rel target
  while IFS= read -r -d '' f; do
    rel="${f#"$src"/}"
    target="$dest/$rel"
    mkdir -p "$(dirname "$target")"
    if (( IS_REINSTALL == 0 )) && [[ -e "$target" || -L "$target" ]]; then
      if ! cmp -s "$f" "$target" 2>/dev/null; then
        mv "$target" "${target}.bak-${BACKUP_TS}"
        ok "backed up ${target} → ${target}.bak-${BACKUP_TS}"
      fi
    fi
    cp -af "$f" "$target"
  done < <(find "$src" \( -type f -o -type l \) -print0)
  ok "$dest"
}

copy_config "$REPO/cava_config"   "$CONFIG_HOME/cava"
copy_config "$REPO/kitty_config"  "$CONFIG_HOME/kitty"
copy_config "$REPO/mako_config"   "$CONFIG_HOME/mako"
copy_config "$REPO/wofi_config"   "$CONFIG_HOME/wofi"
copy_config "$REPO/waybar_config" "$CONFIG_HOME/waybar"

# Marker-strip helper for waybar configs. keep=0 drops everything between
# /* MARKER:BEGIN */ and /* MARKER:END */ including the marker lines. keep=1
# leaves the files COMPLETELY untouched - markers must survive, because the
# apply-time gates in `dotctl apply` (and uninstall.sh's re-strip) locate the
# blocks by those markers; stripping them here would freeze the module on
# permanently, immune to `dotctl set --waybar-* off`. Targets every variant's
# config.jsonc/style.css plus the currently-active
# ~/.config/waybar/{config.jsonc,style.css} (if present), so waybar stops
# referencing the just-opted-out binary on next reload without requiring a
# `dotctl apply` first.
strip_waybar_marker() {
  local marker="$1" keep="$2" f
  (( keep == 1 )) && return 0
  shopt -s nullglob
  local files=(
    "$CONFIG_HOME/waybar/config.jsonc"
    "$CONFIG_HOME/waybar/style.css"
    "$CONFIG_HOME/waybar"/*/config.jsonc
    "$CONFIG_HOME/waybar"/*/style.css
  )
  shopt -u nullglob
  for f in "${files[@]}"; do
    [[ -f "$f" ]] || continue
    awk -v marker="$marker" '
      $0 ~ "/\\* " marker ":BEGIN" { skip = 1; next }
      $0 ~ "/\\* " marker ":END"   { skip = 0; next }
      !skip { print }
    ' "$f" > "$f.tmp" && mv -f "$f.tmp" "$f"
  done
}

# Apply opt-in choices to the waybar configs we just copied. WANT_VPN/WANT_GPU
# = 1 leaves the blocks intact (just strips the marker comments); = 0 drops
# the blocks entirely.
strip_waybar_marker VPN "$WANT_VPN"
strip_waybar_marker GPU "$WANT_GPU"
# VRAM rides the GPU opt-in: a machine with no discrete GPU wants neither.
# With GPU opted in, the wizard/set axis still turns VRAM off independently.
strip_waybar_marker VRAM "$WANT_GPU"
strip_waybar_marker BATTERY "$WANT_BATTERY"

# The dotctl state file is the final authority on module blocks: every
# `dotctl apply` (including the one just below) regenerates the active bar
# from it. An install-time opt-in that disagrees with stale state would be
# silently undone seconds later - the classic symptom is answering yes to
# the GPU prompt and watching the module vanish anyway because an old
# WAYBAR_GPU=off is still in the state file. Sync the three axes to the
# answers just given.
if [[ -f "$CONFIG_HOME/dotctl/config" ]]; then
  sync_state_axis() {
    local key="$1" want="$2" val=off
    (( want == 1 )) && val=on
    grep -q "^${key}=" "$CONFIG_HOME/dotctl/config" &&
      sed -i "s/^${key}=.*/${key}=${val}/" "$CONFIG_HOME/dotctl/config"
  }
  sync_state_axis WAYBAR_VPN      "$WANT_VPN"
  sync_state_axis WAYBAR_GPU      "$WANT_GPU"
  sync_state_axis WAYBAR_VRAM     "$WANT_GPU"
  sync_state_axis WAYBAR_BATTERY  "$WANT_BATTERY"
fi

# Regenerate the active ~/.config/waybar/{config.jsonc,style.css} from the
# user's chosen variant. apply_waybar reads from the variant subdir we just
# stripped, re-injects the active palette + font, and lands a clean active
# config that matches the install-time opt-in choices. Pre-marker installs
# left active configs without /* GPU:BEGIN */ markers, so the strip above
# can't reach them - this catch-up regenerate is what actually fixes the
# "still seeing custom/gpu in waybar" symptom.
if [[ -f "$CONFIG_HOME/dotctl/config" ]] && command -v dotctl >/dev/null 2>&1; then
  info "Re-applying themed config so opt-in changes land in the active bar…"
  dotctl apply || warn "dotctl apply failed - run 'dotctl apply' manually"
fi

# ── Fonts ──────────────────────────────────────────────────────────────────
# Install bundled Nerd Fonts (MesloLGS NF, Phoenix) so waybar chevrons,
# powerline glyphs, distro logos, and wofi menus render correctly.

FONT_DIR="$DATA_HOME/fonts"
info "Installing bundled fonts to $FONT_DIR/…"
mkdir -p "$FONT_DIR"

font_changed=0
for ttf in "$REPO"/fonts/*/*.ttf; do
  [[ -f "$ttf" ]] || continue
  dest="$FONT_DIR/$(basename "$ttf")"
  if [[ -f "$dest" ]] && cmp -s "$ttf" "$dest"; then
    skip "$(basename "$ttf") (unchanged)"
  else
    cp "$ttf" "$dest"
    ok "$(basename "$ttf")"
    font_changed=1
  fi
done

if (( font_changed )); then
  if command -v fc-cache >/dev/null 2>&1; then
    fc-cache -f "$FONT_DIR" 2>/dev/null
    ok "font cache rebuilt"
  else
    warn "fc-cache not found - fonts installed but cache not rebuilt"
    warn "install fontconfig and run: fc-cache -f $FONT_DIR"
  fi
else
  skip "all fonts already up to date"
fi

# ── Fontconfig DPI ─────────────────────────────────────────────────────────
# On pure Wayland (no X server), fontconfig falls back to 75 DPI, which
# makes all fonts render ~22% smaller than the 96 DPI that X/desktop
# environments normally set. If no user fontconfig exists and the current
# DPI is below 96, install a user override so GTK/Pango apps (waybar,
# wofi, mako) render fonts at the expected size.

FC_USER_CONF="$CONFIG_HOME/fontconfig/fonts.conf"
current_dpi=$(fc-match --format='%{dpi}' : 2>/dev/null || echo 0)
current_dpi=${current_dpi%%.*}   # truncate decimal

if (( current_dpi > 0 && current_dpi < 96 )) && [[ ! -f "$FC_USER_CONF" ]]; then
  info "Fontconfig DPI is ${current_dpi} (Wayland default) - setting to 96…"
  mkdir -p "$(dirname "$FC_USER_CONF")"
  cat > "$FC_USER_CONF" <<'FCEOF'
<?xml version="1.0"?>
<!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
<!-- dotctl: override Wayland's default 75 DPI so fonts render at standard
     desktop size. Remove or edit this file if you prefer a different DPI. -->
<fontconfig>
  <match target="pattern">
    <edit name="dpi" mode="assign"><double>96</double></edit>
  </match>
</fontconfig>
FCEOF
  ok "$FC_USER_CONF (DPI 75 → 96)"
elif (( current_dpi >= 96 )); then
  skip "fontconfig DPI already ${current_dpi}"
elif [[ -f "$FC_USER_CONF" ]]; then
  skip "user fontconfig already exists ($FC_USER_CONF)"
fi

# Cycle scripts (copies - user curates IMAGES=() per theme). On first
# install, pre-existing edited scripts are backed up as <name>.bak-<ts>
# (via copy_config); on reinstall shipped scripts are overwritten in
# place. User-authored scripts not shipped by dotctl stay put, untouched.
info "Installing cycle scripts to $CONFIG_HOME/dotctl/cycle/…"
copy_config "$STAGE/cycle" "$CONFIG_HOME/dotctl/cycle"
chmod +x "$CONFIG_HOME/dotctl/cycle"/cycle-hyprpaper-*

# Hypr color templates - apply_hypr reads from ~/.local/share/dotctl/ and
# selects the correct one based on HYPR_CONFIG (legacy or lua).
info "Installing hypr color templates to $DATA_HOME/dotctl/…"
install -Dm644 "$STAGE/hypr/dotctl-colors.conf.tmpl" "$DATA_HOME/dotctl/dotctl-colors.conf.tmpl"
ok "$DATA_HOME/dotctl/dotctl-colors.conf.tmpl (legacy/hyprlang)"
install -Dm644 "$STAGE/hypr/dotctl-colors.lua.tmpl" "$DATA_HOME/dotctl/dotctl-colors.lua.tmpl"
ok "$DATA_HOME/dotctl/dotctl-colors.lua.tmpl (lua v0.55+)"

# Hyprland config format, as the snippet extension: `conf` or `lua`. Uses the
# format saved by `dotctl configure` (an unset key means legacy, same as dotctl).
# Before the wizard has run, go by what hyprland itself loads: hyprland.lua wins
# when present. Parse key=val directly rather than sourcing - same as
# stage/modules/keybinds.
hypr_snippet_ext() {
  local key val
  if [[ -f "$CONFIG_HOME/dotctl/config" ]]; then
    while IFS='=' read -r key val; do
      [[ "$key" == "HYPR_CONFIG" && "${val//\'/}" == "lua" ]] && { echo lua; return 0; }
    done < "$CONFIG_HOME/dotctl/config"
    echo conf
  elif [[ -f "$CONFIG_HOME/hypr/hyprland.lua" ]]; then
    echo lua
  else
    echo conf
  fi
}

# Hypr snippets (keybinds + color stub), only in the format in use. If the
# wizard later picks the other format, `dotctl apply` adds that one's files.
# The color stub is a neutral-grey placeholder so the source= / dofile() line
# resolves immediately - `dotctl apply` overwrites it with real palette-driven
# values on first run.
if [[ -d "$CONFIG_HOME/hypr" ]]; then
  hypr_ext="$(hypr_snippet_ext)"
  hypr_keybinds="$CONFIG_HOME/hypr/dotctl-keybinds.$hypr_ext"
  hypr_colors="$CONFIG_HOME/hypr/dotctl-colors.$hypr_ext"
  info "Installing hypr snippets (.$hypr_ext) to $CONFIG_HOME/hypr/…"
  # Back up an existing keybinds snippet only on FIRST install (same rule as
  # copy_config): on reinstall dotctl owns the file, and a fresh .bak per
  # reinstall just piles up.
  if (( IS_REINSTALL == 0 )) && [[ -e "$hypr_keybinds" ]]; then
    kb_backup="$hypr_keybinds.bak-${BACKUP_TS}"
    mv "$hypr_keybinds" "$kb_backup"
    ok "backed up existing dotctl-keybinds.$hypr_ext → $kb_backup"
  fi
  cp -a "$STAGE/hypr/dotctl-keybinds.$hypr_ext" "$hypr_keybinds"
  ok "$hypr_keybinds"

  if [[ -f "$hypr_colors" ]]; then
    skip "$hypr_colors already exists"
  elif [[ "$hypr_ext" == "lua" ]]; then
    cat > "$hypr_colors" <<'STUB'
-- dotctl - placeholder hyprland color file (neutral grays)
-- This file is overwritten by `dotctl apply` with palette-driven colors.
-- Kept as a stub so hyprland's dofile() directive always resolves.

hl.config({
    general = {
        col = {
            active_border   = { colors = {"rgba(888888ee)", "rgba(aaaaaaee)"}, angle = 45 },
            inactive_border = "rgba(333333aa)",
        },
    },
    decoration = {
        shadow = {
            color = "rgba(000000cc)",
        },
    },
})
STUB
    ok "$hypr_colors (bootstrap stub)"
  else
    cat > "$hypr_colors" <<'STUB'
# dotctl - placeholder hyprland color file (neutral grays)
# This file is overwritten by `dotctl apply` with palette-driven colors.
# Kept as a stub so hyprland's `source = ` directive always resolves.

general {
    col.active_border   = rgba(888888ee) rgba(aaaaaaee) 45deg
    col.inactive_border = rgba(333333aa)
}

decoration {
    shadow {
        color           = rgba(000000cc)
    }
}
STUB
    ok "$hypr_colors (bootstrap stub)"
  fi
else
  warn "$CONFIG_HOME/hypr/ doesn't exist - skipping keybind + color snippets"
fi

# VPN scripts were handled in the main system symlink loop above - nothing
# extra to do here. `stage/snippets/vpn/README.md` documents OpenVPN setup.
if (( WANT_VPN == 1 )); then
  info "VPN setup docs: $STAGE/snippets/vpn/README.md"
  info "VPN first-time setup (dirs, server configs, credentials): vpnctl setup"
fi

# ── Wallpapers ──────────────────────────────────────────────────────────────

PIC_ROOT="$HOME/Pictures/dotctl/wallpapers"

install_wallpaper_dir() {
  local name="$1"
  local src="$REPO/wallpapers/$name"
  local dest="$PIC_ROOT/$name"
  [[ -d "$src" ]] || { warn "wallpaper dir missing in repo: $name"; return 1; }
  mkdir -p "$dest"
  cp -an "$src"/* "$dest/" 2>/dev/null || true
  ok "wallpapers/$name"
}

info "Installing wallpapers to $PIC_ROOT/…"
mkdir -p "$PIC_ROOT"
for name in forest coyote tokyo_night gruvbox ocean decay_green high_contrast; do
  install_wallpaper_dir "$name"
done

# ── waybar Lua-dispatch compatibility check ─────────────────────────────────
# Hyprland 0.54+ dropped the text dispatch IPC that waybar's
# hyprland/workspaces "on-click": "activate" relies on, so workspace-number
# clicks silently fail under a Lua hyprland config. Fixed in waybar PR #5013
# (merged 2026-05-04) but not yet in a tagged release - bump
# WAYBAR_LUA_FIX_VER once it lands so the warning stops firing.
# Refs: Alexays/Waybar#5008, hyprwm/Hyprland#14255.
readonly WAYBAR_LUA_FIX_VER="0.16.0"

check_waybar_lua_dispatch() {
  command -v waybar >/dev/null 2>&1 || return 0

  local ver_raw ver
  ver_raw="$(waybar --version 2>/dev/null | head -1)"   # "Waybar v0.15.0" or "...-254-g9e357f248"
  # git builds (…-N-g<hash>) already carry the patch - nothing to warn about.
  [[ "$ver_raw" == *-g[0-9a-f]* ]] && return 0
  ver="$(printf '%s\n' "$ver_raw" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)"
  [[ -n "$ver" ]] || return 0
  # If the installed release already contains the fix (>= WAYBAR_LUA_FIX_VER),
  # the bar is fine - skip the warning.
  if [[ "$(printf '%s\n%s\n' "$WAYBAR_LUA_FIX_VER" "$ver" | sort -V | head -1)" == "$WAYBAR_LUA_FIX_VER" ]]; then
    return 0
  fi

  # Determine the hyprland config flavor from dotctl state (if configured yet).
  # Parse key=val directly rather than sourcing - same as stage/modules/keybinds.
  local hypr_config="" key val
  if [[ -f "$CONFIG_HOME/dotctl/config" ]]; then
    while IFS='=' read -r key val; do
      [[ "$key" == "HYPR_CONFIG" ]] && { hypr_config="${val//\'/}"; break; }
    done < "$CONFIG_HOME/dotctl/config"
  fi
  # Legacy config is unaffected - the legacy dispatch path still works there.
  [[ "$hypr_config" == "legacy" ]] && return 0

  local lead
  if [[ "$hypr_config" == "lua" ]]; then
    lead="Your dotctl state uses the Lua (v0.55+) hyprland config, and the installed"
  else
    lead="If you use dotctl's Lua (v0.55+) hyprland config, the installed"
  fi

  printf '\n%s%s waybar workspace-number clicks won'\''t work%s\n' "$BOLD" "$YLW" "$RST" >&2
  cat >&2 <<NOTE
${lead} waybar (v${ver}) predates the Lua-dispatch fix
(waybar PR #5013), so clicking the workspace numbers in the bar does nothing.
Hyprland 0.54+ dropped the legacy text dispatch IPC that waybar's
"on-click": "activate" relies on, and the fix isn't in a tagged release yet.

  ${BOLD}Fix:${RST} install ${CYN}waybar-git${RST} (AUR) - it already carries the patch, and
       dotctl's config keeps "on-click": "activate" which is correct once
       waybar is patched. Until then, the ${CYN}‹ ›${RST} chevrons and ${CYN}Super+N${RST}
       still switch workspaces (those don't use waybar's IPC).

  Legacy ${CYN}hyprland.conf${RST} users are not affected.
NOTE
}

# ── Post-install summary ────────────────────────────────────────────────────

cat <<DONE

${BOLD}${GRN}dotctl installed.${RST}

${BOLD}Next steps:${RST}

1. Add dotctl snippets to your hyprland config:

   ${DIM}For hyprland.conf (legacy/hyprlang):${RST}
     ${CYN}source = ~/.config/hypr/dotctl-keybinds.conf${RST}
     ${CYN}source = ~/.config/hypr/dotctl-colors.conf${RST}

   ${DIM}For hyprland.lua (v0.55+):${RST}
     ${CYN}dofile(os.getenv("HOME") .. "/.config/hypr/dotctl-keybinds.lua")${RST}
     ${CYN}dofile(os.getenv("HOME") .. "/.config/hypr/dotctl-colors.lua")${RST}

   Then: ${CYN}hyprctl reload${RST}

2. Run the first-time wizard:

     ${CYN}dotctl configure${RST}

3. Launch your bar if it isn't running:

     ${CYN}waybar & disown${RST}

4. ${BOLD}Recommended:${RST} add these settings for smooth wofi fade animations
   and flicker-free wallpaper cycling:

   ${DIM}For hyprland.conf (legacy/hyprlang):${RST}

     ${CYN}animation = fade,          1, 8,  easeOutQuint${RST}
     ${CYN}animation = layers,        1, 4,  easeOutQuint${RST}
     ${CYN}animation = layersIn,      1, 4,  easeOutQuint, fade${RST}
     ${CYN}animation = layersOut,     1, 3,  easeOutQuint, fade${RST}
     ${CYN}animation = fadeLayersIn,  1, 8,  almostLinear${RST}
     ${CYN}animation = fadeLayersOut, 1, 6,  almostLinear${RST}
     ${CYN}force_default_wallpaper = 0${RST}

   ${DIM}For hyprland.lua (v0.55+):${RST}

     ${CYN}hl.config({${RST}
     ${CYN}    animations = {${RST}
     ${CYN}        animation = {${RST}
     ${CYN}            { "fade",          1, 8, "easeOutQuint" },${RST}
     ${CYN}            { "layers",        1, 4, "easeOutQuint" },${RST}
     ${CYN}            { "layersIn",      1, 4, "easeOutQuint", "fade" },${RST}
     ${CYN}            { "layersOut",     1, 3, "easeOutQuint", "fade" },${RST}
     ${CYN}            { "fadeLayersIn",  1, 8, "almostLinear" },${RST}
     ${CYN}            { "fadeLayersOut", 1, 6, "almostLinear" },${RST}
     ${CYN}        },${RST}
     ${CYN}    },${RST}
     ${CYN}    misc = { force_default_wallpaper = 0 },${RST}
     ${CYN}})${RST}

   Then: ${CYN}hyprctl reload${RST}

5. ${BOLD}Optional:${RST} the ${CYN}keybinds${RST} module is an opt-in wofi cheatsheet
   that reads your hyprland config, follows ${CYN}source =${RST} / ${CYN}dofile()${RST}
   directives recursively, and surfaces every bind that carries a
   trailing ${CYN}# Label${RST} or ${CYN}-- Label${RST} comment. Bind it with:

   ${DIM}Legacy:${RST} ${CYN}bind = ALT, B, exec, keybinds   # Keybinds cheatsheet${RST}
   ${DIM}Lua:${RST}    ${CYN}hl.bind("ALT + B", hl.dsp.exec_cmd("keybinds"))  -- Keybinds cheatsheet${RST}

   See ${CYN}keybinds --help${RST} for the full annotation grammar.

${DIM}VPN module setup (if enabled): $STAGE/snippets/vpn/README.md${RST}

DONE

check_waybar_lua_dispatch
