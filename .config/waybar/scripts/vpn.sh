#!/bin/sh
# Print the capitalized names of active WireGuard interfaces; print nothing when there are none.
ip -o link show type wireguard up | awk -F': ' '{ names = names sep toupper(substr($2, 1, 1)) substr($2, 2); sep = ", " } END { if (names) print names }'
