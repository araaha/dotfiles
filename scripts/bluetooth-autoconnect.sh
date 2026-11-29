#!/bin/bash
MAC=$(bluetoothctl devices | cut -d ' ' -f 2)
adapter="/org/bluez/hci0"
device="$adapter/dev_${MAC//:/_}"
next_attempt=0
was_connected=""

exec 9>"${XDG_RUNTIME_DIR:-/tmp}/bluetooth-autoconnect-$UID.lock"
flock -n 9 || exit 0

while true; do
    state=$(gdbus call --system --dest org.bluez --object-path "$device" \
        --method org.freedesktop.DBus.Properties.Get org.bluez.Device1 Connected 2>/dev/null)

    if [[ "$state" == *true* ]]; then
        [[ "$was_connected" == false ]] && dunstify -t 1000 "Connected to bluetooth headset"
        was_connected=true
        next_attempt=""
    elif [[ "$state" == *false* ]]; then
        was_connected=false
        # A new disconnection starts the grace period.
        if [[ -z "$next_attempt" ]]; then
            next_attempt=$((SECONDS + 10))
        fi

        if (( SECONDS >= next_attempt )); then
            timeout 10 gdbus call --system --dest org.bluez --object-path "$device" --method org.bluez.Device1.Connect >/dev/null 2>&1
            next_attempt=$((SECONDS + 1))
        fi
    fi

    sleep 1
done
