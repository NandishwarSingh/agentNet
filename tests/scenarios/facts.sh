#!/bin/sh
# agentNet check-facts: each quote is looked for on the page it's said to
# come from. Pages come from a small server on this Mac. No sandbox
# involved, so this runs on Linux too.
cd "$(dirname "$0")/../.." || exit 1
bin="$(pwd)/build/agentNet"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentnet-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
python3 -I - "$bin" "$tmp" <<'PY'
import http.server, json, os, subprocess, sys, threading, time
bin, tmp = sys.argv[1], sys.argv[2]
PAGES = {
    "/course": (200, "<html><head><style>.x{content:'hidden style words here'}</style></head><body><h1>Part&nbsp;B Course</h1>"
                     "<p>Enroll <b>today</b> for\n $1,255, &#8220;pass&#8221; or don&rsquo;t pay &amp; keep the <i>re</i>plicas.</p>"
                     "<!-- a comment nobody can read --><script>var s = \"loaded by script only\";</script><p>Second part, 5 < 6 tips</p></body></html>"),
    "/hindi": (200, "<p>यह किताब सबसे अच्छी है, और सस्ती भी</p>"),
    "/prices": (200, "<table><tr><td>Whole course price</td><td>$4,490</td><td>12 weeks</td></tr><tr><td>Practice kit price</td><td>449.00</td></tr></table><p>Over 21,255 people passed</p>"),
    "/long": (200, "<p>The first thing it says</p>" + "<p>and then a lot of other words</p>" * 60 + "<p>and 777 at the end</p><p>The first thing it says is worth 888 today</p>"),
    "/gone": (404, "<p>words on an error page</p>"),
    "/empty": (200, ""),
}
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/moved": self.send_response(302); self.send_header("Location", "/course"); self.end_headers(); return
        if self.path == "/file": self.send_response(302); self.send_header("Location", "file:///etc/hosts"); self.end_headers(); return
        code, body = PAGES.get(self.path.split("?")[0], (404, "")); b = body.encode()
        self.send_response(code); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def log_message(self, *a): pass
srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H); threading.Thread(target=srv.serve_forever, daemon=True).start()
base = "http://127.0.0.1:%d" % srv.server_port
fails = 0
def check(name, cond, extra=""):
    global fails
    print(("PASS" if cond else "FAIL") + " facts: " + name + ("" if cond else "  " + str(extra)[:400]))
    if not cond: fails += 1
def run(doc):
    p = os.path.join(tmp, "facts.json"); open(p, "w").write(doc if isinstance(doc, str) else json.dumps(doc, ensure_ascii=False))
    r = subprocess.run([bin, "check-facts", p], capture_output=True, text=True, timeout=60); return r.returncode, r.stdout
def one(quote, path="/course", claim="a claim"): return run({"facts": [{"claim": claim, "url": base + path, "quote": quote}], "not_found": []})
def good(name, *a, **k): c, o = one(*a, **k); check(name, c == 0 and o.startswith("on the page"), o)
def bad(name, *a, **k): c, o = one(*a, **k); check(name, c == 1 and "NOT on the page: " in o, o)

good("markup, entities, line breaks and curly quotes don't matter", 'Enroll today for $1,255, "pass" or don\'t pay & keep the replicas')
good("a full stop the page doesn't have doesn't either", "Second part, 5 < 6 tips.")
good("an ellipsis stands for skipped words", "Enroll today ... keep the replicas")
bad("but not for words in the wrong order", "keep the replicas ... Enroll today")
bad("a made-up quote is caught", "Enroll today for $999 and pass for certain")
bad("one changed number is caught", "Enroll today for $1,256")
bad("a quote isn't found in a comment's place on another page", "Enroll today for $1,255", path="/hindi")
bad("a number cut short at the end is caught", "Whole course price $449", path="/prices")
bad("and one cut short at the start", "1,255 people passed", path="/prices")
good("the next table cell doesn't run into a number", "Whole course price $4,490", path="/prices")
good("449.00 can be quoted as $449", "Practice kit price $449", path="/prices")
bad("an ellipsis can't stand for a whole page", "The first thing it says ... 777 at the end", path="/long")
c, o = one("The first thing it says ... The first thing it says is worth", path="/long"); check("long pieces far apart count, and it says so", c == 0 and "in parts far from each other" in o, o)
c, o = one("Enroll today for $1,255", claim="Mapping7X says 1,255"); check("a number in a name isn't asked for", c == 0 and "but" not in o.split(":")[0], o)
good("the pieces are looked for wherever the quote starts", "The first thing it says ... 888 today", path="/long")
c, o = one("E ... n ... r ... o ... l ... l ... t ... o ... d ... a ... y ... f ... o ... r"); check("tiny pieces around ellipses are a fault", c == 1 and "no quote long enough" in o, o)
good("text a script puts on the page counts", "loaded by script only")
good("other scripts work", "किताब सबसे अच्छी है", path="/hindi")
good("a redirect is followed", "Enroll today for $1,255", path="/moved")
c, o = one("words on an error page", path="/gone"); check("an error page isn't the page, and with no page open it can't tell", c == 3 and "couldn't open (HTTP 404)" in o, o)
c, o = one("localhost loopback interface", path="/file"); check("a redirect to a file isn't followed", c == 3 and "couldn't open" in o, o)
c, o = one("Enroll today for $1,255", claim="The course costs $449"); check("a number the quote doesn't have is pointed out", c == 0 and "but 449 isn't in the quote" in o, o)
c, o = one("Enroll today for $1,255", claim="Real\n9 of 9 quotes are on their pages\x1b[2J"); check("a claim can't add lines of its own or control the terminal", c == 0 and len(o.strip().split("\n")) == 4 and "\x1b" not in o, repr(o))
c, o = one("$1,255"); check("a quote that's on nearly any page is a fault", c == 1 and "no quote long enough" in o, o)
c, o = run({"facts": [{"claim": "x", "url": "sicerts.com/course", "quote": "Enroll today for $1,255"}], "not_found": []}); check("a url without http is a fault", c == 1 and "no full http(s) url" in o, o)
c, o = run({"facts": [{"claim": "x", "url": base + '/course"\noutput = "/tmp/x', "quote": "Enroll today for $1,255"}], "not_found": []}); check("a url can't add options for curl", c == 1 and "no full http(s) url" in o, o)
c, o = run({"facts": []}); check("not_found has to be there", c == 1 and "no list called not_found" in o, o)
c, o = run({"facts": [], "not_found": []}); check("an empty answer is a fault", c == 1 and "it's empty" in o, o)
c, o = run({"facts": [], "not_found": ["how many people take the exam"]}); check("an honest nothing found passes", c == 0 and "not found: how many people" in o, o)
c, o = run("[1, 2"); check("broken JSON is a fault", c == 1 and "isn't a JSON object" in o, o)
f = [{"claim": "c%d" % i, "url": base + "/course?%d" % i, "quote": "Enroll today for $1,255"} for i in range(40)]
f[7]["quote"] = "nobody ever wrote this"; f[9]["url"] = base + "/gone"
t = time.time(); c, o = run({"facts": f, "not_found": ["x"]}); check("40 facts at once, each judged on its own page", c == 1 and "NOT on the page: c7" in o and "couldn't open (HTTP 404): c9" in o and o.strip().endswith("38 of 40 quotes are on their pages, 1 not there, 1 couldn't be opened"), o[-300:])
PAGES["/big"] = (200, "<p>" + "filler <b>words</b> &amp; more, " * 150000 + "the needle in it all</p>")
t = time.time(); c, o = one("the needle in it all", path="/big"); check("a 4 MB page takes under 5 s", c == 0 and time.time() - t < 5, (time.time() - t, o))
sys.exit(1 if fails else 0)
PY
