#!/bin/bash
# Claude Code status line: model · effort · context · 5h/7d usage
# Dim by default; usage turns yellow at 70%, red at 90%.
jq -r --arg now "$(date +%s)" '
  def c(p): if p >= 90 then "\u001b[31m" elif p >= 70 then "\u001b[33m" else "" end;
  def pct(p): c(p) + "\(p)%" + (if c(p) != "" then "\u001b[0m\u001b[2m" else "" end);
  def left(t): (t - ($now|tonumber)) as $s
    | if $s <= 0 then "" elif $s < 3600 then " \($s/60|floor)m"
      elif $s >= 86400 then " \($s/86400|floor)d\(($s%86400)/3600|floor)h"
      else " \($s/3600|floor)h\(($s%3600)/60|floor)m" end;
  [ .model.display_name,
    (.effort.level // empty),
    (if .fast_mode then "fast" else empty end),
    (.context_window.used_percentage // empty | "ctx \(.)%"),
    (.rate_limits.five_hour // empty | "5h " + pct(.used_percentage) + left(.resets_at)),
    (.rate_limits.seven_day // empty | "7d " + pct(.used_percentage) + left(.resets_at))
  ] | "\u001b[2m" + join(" · ") + "\u001b[0m"
'
