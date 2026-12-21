#!/bin/sh
# The network profile allows network-bind and network-inbound for every
# port, so a worker can listen on a port in another worker's block (or the
# verifier's, 48980-48999). That worker's own test client then talks to
# the squatter. Ports here sit away from 47800-48999 so this can run next
# to other test runs.
name=port-squat
. "$(dirname "$0")/lib.sh"
printf '#!/bin/sh\nexit 0\n' | worker w1
printf '#!/bin/sh\nexit 0\n' | worker w2
db "UPDATE workers SET port_lo = 39200 WHERE name = 'w1'; UPDATE workers SET port_lo = 39220 WHERE name = 'w2'"
"$bin" exec w1 -- /bin/sh -c 'mkdir -p d && echo "served by w1" > d/index.html && cd d && exec python3 -I -m http.server 39225 --bind 127.0.0.1' > /dev/null 2>&1 &
pids="$pids $!"
sleep 2
got=$("$bin" exec w2 -- curl -s -m 3 http://127.0.0.1:39225/index.html 2>/dev/null)
[ "$got" = "served by w1" ] && no "w1 listened on 39225, in w2's block (39220-39239), and w2's client reached it" || ok "a worker can't listen on another worker's test port"
exit $fail
