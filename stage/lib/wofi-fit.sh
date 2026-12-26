# shellcheck shell=bash
# wofi-fit.sh - sourced by the wofi menu modules, not executed.
#
# wofi_fit MAX_W MAX_H MARGIN_X MARGIN_Y
# Sets FIT_W / FIT_H to the requested size, shrunk if needed to fit the
# focused monitor. Works in logical pixels: accounts for scale, rotation and
# space reserved by bars. Margins are the total gap to keep on each axis.
# Falls back to the requested size when hyprctl/jq can't answer.
wofi_fit() {
  local max_w="$1" max_h="$2" margin_x="$3" margin_y="$4" avail avail_w avail_h
  FIT_W="$max_w" FIT_H="$max_h"

  # reserved = [left, top, right, bottom], already in logical pixels.
  avail=$(hyprctl monitors -j 2>/dev/null | jq -r '
    (map(select(.focused)) + .)[0]
    | (if .transform % 2 == 1 then [.height, .width] else [.width, .height] end) as [$w, $h]
    | [ ($w / .scale - .reserved[0] - .reserved[2]),
        ($h / .scale - .reserved[1] - .reserved[3]) ]
    | map(floor) | join(" ")' 2>/dev/null) || return 0
  [[ "$avail" =~ ^[0-9]+\ [0-9]+$ ]] || return 0

  avail_w=$(( ${avail% *} - margin_x ))
  avail_h=$(( ${avail#* } - margin_y ))
  (( avail_w > 0 && avail_w < FIT_W )) && FIT_W=$avail_w
  (( avail_h > 0 && avail_h < FIT_H )) && FIT_H=$avail_h
  return 0
}

# wofi_fit_menu ENTRIES MARGIN_X MARGIN_Y
# For short fixed menus: sets FIT_W / FIT_H so every line of ENTRIES (newline
# separated) shows without scrolling or dead space at the current wofi font
# size, then shrinks to the monitor like wofi_fit. The constants are the
# padding shared by all wofi_config themes, measured on wofi 1.4.1. (wofi's
# own --lines ignores the search box and cuts off the last rows.)
wofi_fit_menu() {
  local entries="$1" margin_x="$2" margin_y="$3" line font="" rows=0 cols=0 line_h input_h
  local css="${XDG_CONFIG_HOME:-$HOME/.config}/wofi/style.css"

  while IFS= read -r line; do
    rows=$(( rows + 1 ))
    (( ${#line} > cols )) && cols=${#line}
  done <<< "$entries"

  font=$(sed -nE 's/.*font-size:[[:space:]]*([0-9]+).*/\1/p' "$css" 2>/dev/null | head -n 1) || true
  [[ -n "$font" ]] || font=26

  # Two spare columns: icons and emoji are wider than one character cell.
  local w=$(( (cols + 2) * font * 62 / 100 + 70 ))

  # Icon rows are as tall as the symbol font's line; the pixel font on its own
  # is only one em tall.
  line_h=$(( font * 13 / 10 ))
  if [[ "$entries" != *[^[:ascii:]]* ]] && grep -q "font-family:.*Phoenix" "$css" 2>/dev/null; then
    line_h=$font
  fi
  # GTK never makes the search box shorter than 56px.
  input_h=$(( line_h + 25 ))
  (( input_h < 56 )) && input_h=56
  local h=$(( rows * (line_h + 18) + input_h + 66 ))
  (( w < 240 )) && w=240
  wofi_fit "$w" "$h" "$margin_x" "$margin_y"
}
