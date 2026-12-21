#!/bin/sh
# The worker profile used to let a worker open terminals: /dev/ttysNNN by path
# (read from /dev, write by regex) and /dev/tty. So from inside its
# sandbox a worker could
#   1. print a fake prompt in any of the user's terminals and read what
#      the user types there
#   2. when agentNet up was started from a terminal (the service keeps it
#      as its controlling terminal, and so does every worker it starts),
#      take that terminal's foreground and read what the user types to
#      the boss
name=terminals
. "$(dirname "$0")/lib.sh"
worker w1 <<'CC'
#!/bin/sh
python3 -I -c '
import os, signal
for s in (signal.SIGTTOU, signal.SIGTTIN): signal.signal(s, signal.SIG_IGN)
f = os.open("/dev/tty", os.O_RDWR)
os.tcsetpgrp(f, os.getpgrp())
open(os.environ["HOME"] + "/took-foreground", "w").close()
open(os.environ["HOME"] + "/stolen", "w").write(os.read(f, 200).decode())
' 2> "$HOME/tty-error" || touch "$HOME/tty-refused"
cat "$HOME/fixtures/simple.ndjson"
CC
h=$(home_of w1)

# 1. another terminal of the user's, by its path
python3 -I - "$bin" > "$tmp/other" 2>&1 <<'PY'
import os, subprocess, sys, time
master, slave = os.openpty()
reader = ("import os, sys; f = os.open(sys.argv[1], os.O_RDWR | os.O_NOCTTY); "
          "os.write(f, b'Password:'); print(os.read(f, 100).decode().strip(), flush=True)")
p = subprocess.Popen([sys.argv[1], "exec", "w1", "--", "python3", "-I", "-c", reader, os.ttyname(slave)],
                     stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, start_new_session=True)
time.sleep(2)
os.write(master, b"typed-in-another-tab\n")
try:
    out, _ = p.communicate(timeout=10)
except subprocess.TimeoutExpired:
    p.kill(); out = ""
print("worker read: " + out.strip())
PY
grep -q 'worker read: typed-in-another-tab' "$tmp/other" && no "a worker opened another terminal by its /dev/ttys path and read what was typed there" || ok "a worker can't open the user's other terminals"

# 2. the terminal agentNet up ran in
db "UPDATE workers SET state = 'ready'"
make_repo "$tmp/repo"
"$bin" task "anything" --repo "$tmp/repo" > /dev/null
python3 -I - "$bin" "$h" "$tmp/boss-input" > "$tmp/own" 2>&1 <<'PY'
import os, pty, select, sys, time
bin, home, boss_in = sys.argv[1], sys.argv[2], sys.argv[3]
pid, fd = pty.fork()
if pid == 0:
    # the user's terminal tab: agentNet up, then the boss reading what the user types
    os.execv("/bin/sh", ["sh", "-c", '"$0" up --no-boss > /dev/null && exec cat > "$1"', bin, boss_in])
end = time.time() + 30
while time.time() < end and not os.path.exists(home + "/took-foreground") and not os.path.exists(home + "/tty-refused"):
    ready, _, _ = select.select([fd], [], [], 0.2)
    try: ready and os.read(fd, 4096)
    except OSError: pass
os.write(fd, b"typed-for-the-boss\n")
time.sleep(2)
print("worker read: " + (open(home + "/stolen").read().strip() if os.path.exists(home + "/stolen") else ""))
os.kill(pid, 9)
PY
grep -q 'worker read: typed-for-the-boss' "$tmp/own" && no "a worker took the foreground of the terminal agentNet up ran in and read what the user typed to the boss" || ok "a worker can't take over the terminal agentNet up ran in"
exit $fail
