#!/bin/sh
# A stale service row whose pid now belongs to another agentNet process
# (here agentNet events) used to count as the service: up did nothing and
# down stopped that process.
name=service-pid
. "$(dirname "$0")/lib.sh"
"$bin" tasks > /dev/null
"$bin" events > /dev/null 2>&1 &
other=$!; pids="$other"
sleep 0.3
db "INSERT INTO service (id, pid, started_at, proc_start) VALUES (1, $other, 0, 'Mon Jan  1 00:00:00 2001')"
"$bin" down > "$tmp/down" 2>&1
kill -0 "$other" 2>/dev/null && ok "down leaves another process with the old pid alone" || no "down stopped it: $(cat "$tmp/down")"
"$bin" up --no-boss > "$tmp/up" 2>&1
now=$(db "SELECT pid FROM service")
[ -n "$now" ] && [ "$now" != "$other" ] && ok "up starts the service" || no "up: $(cat "$tmp/up")"
TZ=Asia/Tokyo "$bin" up --no-boss 2>&1 | grep -q "already running" && ok "the service is recognised from another time zone" || no "time zone"
"$bin" down > /dev/null
kill -0 "$now" 2>/dev/null && no "down left the service running" || ok "and down stops it"
exit $fail
