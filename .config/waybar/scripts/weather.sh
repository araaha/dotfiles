#!/bin/sh

config="${XDG_CONFIG_HOME:-$HOME/.config}/waybar-weather.env"
api="https://api.open-meteo.com/v1/forecast"
cache="${XDG_CACHE_HOME:-$HOME/.cache}/waybar-weather"

render() {
    # Use proportional separators; Meslo's monospace cells keep thin spaces wide.
    sed 's/[  ]/<span font_family="sans-serif" size="small"> <\/span>/g' |
    sed 's/\(\|\|\|\|\|\|\|\|\|\|\|\|\|\|\|\)/<span font_family="Weather Icons">\1<\/span>/g'
}

# Print Waybar JSON: line 1 is the bar text, line 2 the sunset tooltip.
emit() {
    jq -nc \
        --arg text "$(printf '%s\n' "$1" | sed -n 1p | render)" \
        --arg tooltip "$(printf '%s\n' "$1" | sed -n 2p | render)" \
        '{text: $text, tooltip: $tooltip}'
}

fallback() {
    if [ -r "$cache" ]; then
        emit "$(cat "$cache")"
    else
        emit "Weather unavailable"
    fi
    exit 0
}

# Sets latitude, longitude and timezone; kept out of this public repo.
[ -r "$config" ] && . "$config"
[ -n "$latitude" ] && [ -n "$longitude" ] && [ -n "$timezone" ] || fallback

weather=$(curl -fs --get \
    --connect-timeout 2 \
    --max-time 5 \
    "$api" \
    --data-urlencode "latitude=$latitude" \
    --data-urlencode "longitude=$longitude" \
    --data-urlencode "current=temperature_2m,apparent_temperature,weather_code,is_day" \
    --data-urlencode "daily=sunset" \
    --data-urlencode "timezone=$timezone" \
    --data-urlencode "forecast_days=1") || fallback

values=$(printf '%s\n' "$weather" | jq -er '
    [
        .current.temperature_2m,
        .current.apparent_temperature,
        .current.weather_code,
        .daily.sunset[0],
        .current.is_day
    ]
    | if any(.[]; . == null)
      then error("missing data")
      else @tsv
      end
') || fallback

IFS="$(printf '\t')" read -r temp feels code sunset is_day <<EOF
$values
EOF

temp=$(printf '%.0f' "$temp")
feels=$(printf '%.0f' "$feels")
[ "$temp" = "-0" ] && temp=0
[ "$feels" = "-0" ] && feels=0

sunset=${sunset#*T}
sunset=$(printf '%.5s' "$sunset")
# Set the condition to the day icon ($1) or the night icon ($2).
icon() {
    if [ "$is_day" = 1 ]; then condition=$1; else condition=$2; fi
}

condition=""
case "$code" in
    0)                    icon "" "" ;;  # clear sky: day, night
    1)                    icon "" "" ;;  # mainly clear: day, night
    2)                    icon "" "" ;;  # partly cloudy: day, night
    3)                    condition="" ;;  # overcast
    45|48)                icon "" "" ;;  # fog and rime fog: day, night
    51|53|55)             condition="" ;;  # drizzle
    56|57)                condition="" ;;  # freezing drizzle
    61|63|65)             condition="" ;;  # rain
    66|67)                condition="" ;;  # freezing rain
    71|73|75|77|85|86)    condition="" ;;  # snow and snow showers
    80|81|82)             condition="" ;;  # rain showers
    95|96|97|99)          condition="" ;;  # thunderstorm
esac

output="$feels°${condition:+  $condition}"
tooltip="$sunset"

printf '%s\n' "$output" "$tooltip" > "$cache"
emit "$(cat "$cache")"
