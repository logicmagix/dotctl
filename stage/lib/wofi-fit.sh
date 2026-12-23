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
