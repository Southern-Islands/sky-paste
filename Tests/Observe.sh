#!/bin/bash
# Only target the test executable. Never look up names or emit connection addresses.
set -eu
.build/render --demo &
pid=$!
nettop -n -P -L 9 -s 1 -p "$pid" -J bytes_in,bytes_out > .build/traffic.csv &
observer=$!
failure=0
wait "$pid" || failure=1
wait "$observer" || failure=1
awk -F, 'NR>1 && $1 != "" { rows++; inbound += $2; outbound += $3 }
END {print "TCP/UDP process rows:", rows+0, "bytes in:", inbound+0, "out:", outbound+0
if (NR == 0 || inbound || outbound) exit 1}' .build/traffic.csv
exit "$failure"
