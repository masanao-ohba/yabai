#!/usr/bin/env bash
# resize-width.sh — grow / shrink the focused window's width
#
# Usage: resize-width.sh grow|shrink
#
# The edge that moves follows the neighbors, not a key direction:
#   neighbor east only   → right edge moves
#   neighbor west only   → left edge moves
#   neighbors both sides → both edges move by half (window stays centered)
#   floating window      → right edge moves
#
# Both-sides case: one edge belongs to the window's parent node (inner fence),
# the other to an ancestor (outer fence). Moving the outer fence widens the
# parent node, which shifts the inner fence by its ratio. The outer fence is
# moved first and the inner delta is pre-compensated, so no frame polling is
# needed (reported frames lag behind a resize by ~0.2s).
#
# Manual widths are temporary: apply-layout.sh restores the layout
# specification on the next window_created / window_destroyed signal.

set -u

STEP=80

case "${1:-}" in
  grow)   sign=1 ;;
  shrink) sign=-1 ;;
  *) echo "usage: $0 grow|shrink" >&2; exit 2 ;;
esac

# Key repeat fires faster than one run (~0.5s); drop presses while running.
# A lock older than 5s is left over from a killed run and is taken over.
LOCKDIR="/tmp/yabai-resize.lock"
if ! mkdir "$LOCKDIR" 2>/dev/null; then
  [ $(( $(date +%s) - $(stat -f %m "$LOCKDIR" 2>/dev/null || echo 0) )) -gt 5 ] || exit 0
  rmdir "$LOCKDIR" 2>/dev/null; mkdir "$LOCKDIR" 2>/dev/null || exit 0
fi
trap 'rmdir "$LOCKDIR" 2>/dev/null' EXIT

win=$(yabai -m query --windows --window 2>/dev/null) || exit 0

if [ "$(jq -r '."is-floating"' <<<"$win")" = "true" ]; then
  yabai -m window --resize "right:$(( STEP * sign )):0"
  exit 0
fi

east=$(yabai -m query --windows --window east 2>/dev/null) || east=""
west=$(yabai -m query --windows --window west 2>/dev/null) || west=""

if [ -z "$east" ] && [ -z "$west" ]; then
  exit 0
elif [ -z "$west" ]; then
  yabai -m window --resize "right:$(( STEP * sign )):0"
  exit 0
elif [ -z "$east" ]; then
  yabai -m window --resize "left:$(( -STEP * sign )):0"
  exit 0
fi

# Neighbors on both sides: move each edge outward by h (inward when shrinking).
plan=$(jq -rn --argjson w "$win" --argjson e "$east" --argjson v "$west" \
  --argjson h "$(( STEP / 2 * sign ))" '
  ($w.frame.x) as $l | ($w.frame.x + $w.frame.w) as $r |
  if $w."split-type" == "vertical" and $w."split-child" == "first_child" then
    # inner fence = east; parent node spans [l, east right]
    (($r + $e.frame.x) / 2 - $l) / ($e.frame.x + $e.frame.w - $l) as $ratio |
    "left \(-$h) right \($h + $h * (1 - $ratio) | round)"
  elif $w."split-type" == "vertical" and $w."split-child" == "second_child" then
    # inner fence = west; parent node spans [west left, r]
    (($v.frame.x + $v.frame.w + $l) / 2 - $v.frame.x) / ($r - $v.frame.x) as $ratio |
    "right \($h) left \(-($h + $h * $ratio) | round)"
  else
    # both fences belong to ancestors; no compensation
    "left \(-$h) right \($h)"
  end')

read -r side1 d1 side2 d2 <<<"$plan"
yabai -m window --resize "${side1}:${d1}:0"
yabai -m window --resize "${side2}:${d2}:0"
exit 0
