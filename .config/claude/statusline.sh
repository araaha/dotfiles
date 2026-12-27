#!/bin/bash
# Claude Code status line, laid out like the nvim statusline (lua/ui/statusline.lua):
#   left:  project folder (vim mode is shown by Claude Code's built-in indicator)
#   right: uair countdown, model/effort, context, 5-hour and 7-day usage
# Context is measured against the auto-compact window (autoCompactWindow).

IFS=$'\037' read -r project model effort pct five seven <<EOT
$(jq -r '[(.workspace.project_dir // .workspace.current_dir // .cwd // ""),
          (.model.id // "" | ltrimstr("claude-") | split("-")[0]),
          (.effort.level // ""),
          (.context_window.used_percentage // "" | tostring),
          (.rate_limits.five_hour.used_percentage // "" | tostring),
          (.rate_limits.seven_day.used_percentage // "" | tostring)] | join("\u001f")')
EOT

# nvim statusline palette
dark=242424
accent=7DAEA3 insert=9DC365 replace=D3869B cmdline=FE8019 terminal=E6DBAF
error=fb4934

rgb() { printf '%d;%d;%d' "0x${1:0:2}" "0x${1:2:2}" "0x${1:4:2}"; }

# block BG FG TEXT: appends to $line and its visible width to $width
block() {
    line+=$'\e[48;2;'"$(rgb "$1")"$'m\e[38;2;'"$(rgb "$2")"'m'" $3 "$'\e[0m'
    width=$((width + ${#3} + 2))
}

# Left: the project folder.
line="" width=0
if [ -n "$project" ]; then
    [ "$project" = "$HOME" ] && name="~" || name=${project##*/}
    block "$dark" "$accent" "$name"
fi
left=$line left_width=$width

# Right: a percentage block turns red from 80%.
pctblock() { local bg=$1; [ "${2%.*}" -ge 80 ] && bg=$error; block "$bg" "$dark" "$3"; }
line="" width=0
if command -v uairctl >/dev/null; then
    time=$(timeout 0.5 uairctl fetch '{time}' 2>/dev/null)
    [ -n "$time" ] && [ "$time" != "00:00" ] && block "$insert" "$dark" "$time"
fi
# Effort is its first letter; "max" stays whole so it can't be read as medium.
case $effort in low|medium|high|xhigh) effort=${effort:0:1} ;; esac
m=$model; [ -n "$effort" ] && m="$model/$effort"
[ -n "$m" ]     && block "$cmdline" "$dark" "$m"
[ -n "$pct" ]   && pctblock "$replace" "$pct" "${pct%.*}% ctx"
[ -n "$five" ]  && pctblock "$accent" "$five" "5h ${five%.*}%"
[ -n "$seven" ] && pctblock "$terminal" "$seven" "7d ${seven%.*}%"
right=$line right_width=$width

# Fill the middle so the right side ends at the terminal's edge. Claude Code
# indents the status line by 2 columns and keeps the last 3 free.
gap=$(( ${COLUMNS:-80} - 5 - left_width - right_width ))
[ "$gap" -lt 1 ] && gap=1
printf '%s%*s%s\n' "$left" "$gap" "" "$right"
