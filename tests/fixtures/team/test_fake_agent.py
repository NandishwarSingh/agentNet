#!/usr/bin/python3 -I
import json
import os
import shlex
import shutil
import subprocess
import tempfile
import threading
import time
import unittest


HERE = os.path.dirname(os.path.abspath(__file__))
FAKE = os.path.join(HERE, "fake-agent")


def json_text(obj):
    return shlex.quote(json.dumps(obj))


def print_hook(obj):
    return "printf '%s\\n' " + json_text(obj)


def append_hits(path):
    return "printf '%s\\n' hit >> " + shlex.quote(path)


def capture_hook(path, output=None):
    parts = [
        "cat >> " + shlex.quote(path),
        "printf '\\n' >> " + shlex.quote(path),
    ]
    if output is not None:
        parts.append(print_hook(output))
    return "; ".join(parts)


class FakeAgentTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        # macOS's temp folder is reached through a link, and the agent reports real paths
        root = os.path.realpath(self.tmp.name)
        self.home = os.path.join(root, "home")
        self.work = os.path.join(root, "work")
        self.dist = os.path.join(root, "bin")
        for path in (self.home, self.work, self.dist):
            os.makedirs(path)
        self.cc = self.copy_as("command-code")
        self.cl = self.copy_as("claude")

    def copy_as(self, name):
        target = os.path.join(self.dist, name)
        shutil.copy(FAKE, target)
        os.chmod(target, 0o755)
        return target

    def write_script(self, name, steps):
        folder = os.path.join(self.home, "scripts")
        os.makedirs(folder, exist_ok=True)
        with open(os.path.join(folder, name + ".jsonl"), "w", encoding="utf-8") as f:
            for step in steps:
                f.write(json.dumps(step) + "\n")

    def write_cc_settings(self, hooks):
        folder = os.path.join(self.home, ".commandcode")
        os.makedirs(folder, exist_ok=True)
        with open(os.path.join(folder, "settings.json"), "w", encoding="utf-8") as f:
            json.dump({"hooks": hooks}, f)

    def write_file(self, path, text):
        with open(path, "w", encoding="utf-8") as f:
            f.write(text)

    def read_file(self, path):
        with open(path, "r", encoding="utf-8") as f:
            return f.read()

    def run_fake(self, exe, args):
        env = dict(os.environ)
        env["HOME"] = self.home
        return subprocess.run(
            [exe] + args,
            cwd=self.work,
            env=env,
            capture_output=True,
            text=True,
            timeout=10,
        )

    def parse_stdout(self, result):
        lines = [line for line in result.stdout.splitlines() if line.strip()]
        return [json.loads(line) for line in lines]

    def run_cc(self, prompt, script=None):
        if script is not None:
            self.write_script("s", script)
            prompt = prompt + " script:s"
        return self.run_fake(self.cc, ["-p", prompt, "--output-format", "json"])

    def run_claude(self, prompt, script=None, hooks=None):
        if script is not None:
            self.write_script("s", script)
            prompt = prompt + " script:s"
        settings = {"hooks": hooks or {}}
        args = ["-p", "--settings", json.dumps(settings)]
        if prompt:
            args += ["--", prompt]
        return self.run_fake(self.cl, args)

    def seen(self):
        path = os.path.join(self.home, "seen.jsonl")
        if not os.path.exists(path):
            return []
        with open(path, "r", encoding="utf-8") as f:
            return [json.loads(line) for line in f if line.strip()]

    def captured(self, path):
        with open(path, "r", encoding="utf-8") as f:
            return [json.loads(line) for line in f if line.strip()]

    def event_lines(self, result):
        events = self.parse_stdout(result)
        return [e["event"] for e in events if e["type"] == "event"]

    def test_command_code_status(self):
        result = self.run_fake(self.cc, ["status"])
        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stdout.strip(), "Authentication verified")

    def test_claude_auth_status(self):
        result = self.run_fake(self.cl, ["auth", "status"])
        self.assertEqual(result.returncode, 0)
        self.assertEqual(
            json.loads(result.stdout),
            {"loggedIn": True, "authMethod": "claude.ai"})

    def test_command_code_run_events_and_args(self):
        self.write_script("ignored", [{"say": "wrong"}])
        self.write_script("basic", [
            {"tool": "write", "path": "hello.txt", "content": "hi"},
            {"tool": "read", "path": "hello.txt"},
            {"say": "finished"},
        ])
        prompt = "please run script:ignored and then script:basic"
        args = ["-p", prompt, "--output-format", "json", "--model", "m1"]
        result = self.run_fake(self.cc, args)
        self.assertEqual(result.returncode, 0, result.stderr)

        self.assertEqual(
            self.read_file(os.path.join(self.home, "last-args")).splitlines(), args)
        self.assertEqual(
            self.read_file(os.path.join(self.home, "last-prompt")), prompt)

        events = self.parse_stdout(result)
        first = events[0]
        self.assertEqual(first["event"]["type"], "run_start")
        session_id = first["event"]["sessionId"]
        self.assertTrue(session_id)

        wrapped = self.event_lines(result)
        self.assertTrue(any(e["type"] == "turn_start" for e in wrapped))
        queued = [e for e in wrapped if e["type"] == "tool_queued"]
        completed = [e for e in wrapped if e["type"] == "tool_completed"]
        self.assertEqual([e["toolCallId"] for e in queued], ["t1", "t2"])
        absolute = os.path.join(self.work, "hello.txt")
        self.assertEqual(queued[0]["toolName"], "write_file")
        self.assertEqual(
            queued[0]["input"], {"file_path": absolute, "content": "hi"})
        self.assertEqual(queued[1]["toolName"], "read_file")
        self.assertEqual(queued[1]["input"], {"absolute_path": absolute})
        self.assertIn(absolute, completed[0]["result"][0]["text"])
        self.assertEqual(completed[1]["result"][0]["text"], "hi")

        last = events[-1]
        self.assertEqual(last["type"], "result")
        self.assertEqual(last["sessionId"], session_id)
        self.assertEqual(last["finalText"], "finished")
        self.assertEqual(self.read_file(absolute), "hi")

    def test_claude_run_events_hooks_and_errors(self):
        old_file = os.path.join(self.work, "a.txt")
        self.write_file(old_file, "old")
        pre_log = os.path.join(self.home, "pre.jsonl")
        post_log = os.path.join(self.home, "post.jsonl")
        upper_hits = os.path.join(self.home, "upper-hits")
        lower_hits = os.path.join(self.home, "lower-hits")
        hooks = {
            "PreToolUse": [
                {"matcher": "", "hooks": [
                    {"type": "command", "command": capture_hook(pre_log), "timeout": 10},
                ]},
                {"matcher": "Edit", "hooks": [
                    {"type": "command", "command": append_hits(upper_hits), "timeout": 10},
                ]},
                {"matcher": "write|edit", "hooks": [
                    {"type": "command", "command": append_hits(lower_hits), "timeout": 10},
                ]},
            ],
            "PostToolUse": [{"matcher": "*", "hooks": [
                {"type": "command", "command": capture_hook(post_log), "timeout": 10},
            ]}],
        }
        weird_command = r'''printf 'he said "hi"\n'; printf 'err\\path\n' >&2; exit 2'''
        weird_output = 'he said "hi"\n' + 'err\\path\n'
        steps = [
            {"tool": "read", "path": "a.txt"},
            {"tool": "edit", "path": "a.txt", "old": "old", "new": "new"},
            {"tool": "shell", "command": "printf out; printf err >&2"},
            {"tool": "read", "path": "missing.txt"},
            {"tool": "edit", "path": "a.txt", "old": "nope", "new": "x"},
            {"tool": "shell", "command": weird_command},
            {"say": 'claude done "x"'},
        ]
        result = self.run_claude("go", steps, hooks)
        self.assertEqual(result.returncode, 0, result.stderr)

        events = self.parse_stdout(result)
        init = events[0]
        self.assertEqual(init["type"], "system")
        self.assertEqual(init["subtype"], "init")
        session_id = init["session_id"]
        self.assertTrue(session_id)

        tool_uses = []
        results = []
        for event in events:
            if event["type"] == "assistant":
                for item in event["message"]["content"]:
                    if item["type"] == "tool_use":
                        tool_uses.append(item)
            if event["type"] == "user":
                for item in event["message"]["content"]:
                    if item["type"] == "tool_result":
                        results.append(item)

        self.assertEqual(
            [t["name"] for t in tool_uses],
            ["Read", "Edit", "Bash", "Read", "Edit", "Bash"])
        self.assertEqual(tool_uses[0]["input"], {"file_path": old_file})
        self.assertEqual(tool_uses[1]["input"], {
            "file_path": old_file, "old_string": "old", "new_string": "new"})
        self.assertEqual(
            tool_uses[2]["input"], {"command": "printf out; printf err >&2"})

        self.assertEqual(results[0]["content"], "old")
        self.assertFalse(results[0]["is_error"])
        self.assertIn("File edited", results[1]["content"])
        self.assertFalse(results[1]["is_error"])
        self.assertEqual(results[2]["content"], "outerr")
        self.assertFalse(results[2]["is_error"])
        self.assertTrue(results[3]["is_error"])
        self.assertIn("Error", results[3]["content"])
        self.assertTrue(results[4]["is_error"])
        self.assertIn("Error", results[4]["content"])
        self.assertTrue(results[5]["is_error"])
        self.assertEqual(results[5]["content"], weird_output)
        self.assertEqual(self.read_file(old_file), "new")

        pre = self.captured(pre_log)
        self.assertEqual(len(pre), 6)
        self.assertEqual(pre[0]["hook_event_name"], "PreToolUse")
        self.assertEqual(pre[0]["permission_mode"], "bypass")
        self.assertEqual(pre[0]["cwd"], self.work)
        self.assertEqual(pre[0]["session_id"], session_id)
        self.assertEqual(pre[0]["tool_name"], "Read")
        self.assertEqual(pre[0]["tool_input"], {"file_path": old_file})
        self.assertNotIn("tool_display_name", pre[0])
        self.assertTrue(pre[0]["transcript_path"])
        self.assertTrue(pre[0]["tool_use_id"])

        post = self.captured(post_log)
        self.assertEqual(len(post), 6)
        self.assertEqual(post[0]["hook_event_name"], "PostToolUse")
        self.assertEqual(post[0]["tool_response"], "old")
        self.assertEqual(post[2]["tool_name"], "Bash")
        self.assertEqual(post[2]["tool_response"], "outerr")
        self.assertNotIn("tool_display_name", post[0])

        with open(upper_hits, "r", encoding="utf-8") as f:
            self.assertEqual(len([line for line in f if line.strip()]), 2)
        self.assertFalse(os.path.exists(lower_hits))

        last = events[-1]
        self.assertEqual(last["type"], "result")
        self.assertEqual(last["result"], 'claude done "x"')
        self.assertEqual(last["session_id"], session_id)

    def test_denied_write_retried_and_if_denied_runs_first(self):
        flag = os.path.join(self.home, "flag")
        side = os.path.join(self.home, "side")
        deny = print_hook({
            "hookSpecificOutput": {
                "permissionDecision": "deny",
                "permissionDecisionReason": "wait",
            }
        })
        deny_side = print_hook({
            "hookSpecificOutput": {
                "permissionDecision": "deny",
                "permissionDecisionReason": "side missing",
            }
        })
        command = (
            "if [ ! -f {flag} ]; then touch {flag}; {deny}; "
            "elif [ ! -f {side} ]; then {deny_side}; fi"
        ).format(flag=shlex.quote(flag), side=shlex.quote(side),
                 deny=deny, deny_side=deny_side)
        self.write_cc_settings({
            "PreToolUse": [{"matcher": "*", "hooks": [
                {"type": "command", "command": "exit 3", "timeout": 10},
                {"type": "command", "command": command, "timeout": 10},
            ]}],
        })
        steps = [{
            "tool": "write",
            "path": "b.txt",
            "content": "hello",
            "retry": True,
            "if_denied": [{"touch": "side"}],
        }]
        result = self.run_cc("retry please", steps)
        self.assertEqual(result.returncode, 0, result.stderr)

        self.assertEqual(self.read_file(os.path.join(self.work, "b.txt")), "hello")
        self.assertTrue(os.path.exists(side))

        seen = self.seen()
        denied = [e for e in seen if e["event"] == "denied"]
        ran = [e for e in seen if e["event"] == "ran"]
        errors = [e for e in seen if e["event"] == "hook-error"]
        self.assertEqual(len(denied), 1)
        self.assertEqual(denied[0]["tool"], "write_file")
        self.assertEqual(denied[0]["reason"], "wait")
        self.assertEqual(len(ran), 1)
        self.assertTrue(ran[0]["ok"])
        self.assertEqual(len(errors), 2)
        self.assertEqual(errors[0]["reason"], "exit 3")

        wrapped = self.event_lines(result)
        queued = [e["toolCallId"] for e in wrapped if e["type"] == "tool_queued"]
        completed = [e["toolCallId"] for e in wrapped if e["type"] == "tool_completed"]
        self.assertEqual(queued, ["t1", "t2"])
        self.assertEqual(completed, ["t1", "t2"])
        self.assertEqual(self.parse_stdout(result)[-1]["finalText"], "done")

    def test_context_matcher_and_hook_timeout(self):
        self.write_file(os.path.join(self.work, "r.txt"), "data")
        pre_log = os.path.join(self.home, "pre.jsonl")
        post_log = os.path.join(self.home, "post.jsonl")
        hits = os.path.join(self.home, "hits")
        pre_output = {"hookSpecificOutput": {"additionalContext": "pre note"}}
        post_output = {"hookSpecificOutput": {"additionalContext": "post note"}}
        self.write_cc_settings({
            "PreToolUse": [
                {"matcher": "", "hooks": [
                    {"type": "command",
                     "command": capture_hook(pre_log, pre_output), "timeout": 10},
                ]},
                {"matcher": "write|edit", "hooks": [
                    {"type": "command", "command": append_hits(hits), "timeout": 10},
                ]},
                {"matcher": "WRITE", "hooks": [
                    {"type": "command", "command": "sleep 3", "timeout": 0.2},
                ]},
            ],
            "PostToolUse": [{"matcher": "*", "hooks": [
                {"type": "command",
                 "command": capture_hook(post_log, post_output), "timeout": 10},
            ]}],
        })
        steps = [
            {"tool": "read", "path": "r.txt"},
            {"tool": "write", "path": "c.txt", "content": "x"},
        ]
        result = self.run_cc("ctx", steps)
        self.assertEqual(result.returncode, 0, result.stderr)

        seen = self.seen()
        contexts = [(e["when"], e["text"]) for e in seen if e["event"] == "context"]
        self.assertIn(("PreToolUse", "pre note"), contexts)
        self.assertIn(("PostToolUse", "post note"), contexts)
        timeouts = [e for e in seen if e["event"] == "hook-error"]
        self.assertEqual(len(timeouts), 1)
        self.assertEqual(timeouts[0]["reason"], "timed out")
        with open(hits, "r", encoding="utf-8") as f:
            self.assertEqual(len([line for line in f if line.strip()]), 1)

        absolute_read = os.path.join(self.work, "r.txt")
        absolute_write = os.path.join(self.work, "c.txt")
        pre = self.captured(pre_log)
        self.assertEqual(len(pre), 2)
        self.assertEqual(pre[0]["tool_name"], "read_file")
        self.assertEqual(pre[0]["tool_display_name"], "READ")
        self.assertEqual(pre[0]["tool_input"], {"absolute_path": absolute_read})
        self.assertEqual(pre[1]["tool_name"], "write_file")
        self.assertEqual(pre[1]["tool_display_name"], "WRITE")
        self.assertEqual(pre[1]["tool_input"], {
            "file_path": absolute_write, "content": "x"})

        post = self.captured(post_log)
        self.assertEqual(len(post), 2)
        self.assertEqual(post[0]["tool_response"], "data")
        self.assertIn(absolute_write, post[1]["tool_response"])

    def test_wait_file_touch_and_wait_timeout(self):
        signal = os.path.join(self.home, "signal")
        timer = threading.Timer(0.2, lambda: self.write_file(signal, ""))
        timer.start()
        try:
            steps = [
                {"wait_file": "signal", "seconds": 2},
                {"touch": "done"},
                {"wait_file": os.path.join(self.home, "done"), "seconds": 1},
                {"wait_file": "never", "seconds": 0.2},
                {"say": "waited"},
            ]
            result = self.run_cc("wait", steps)
        finally:
            timer.cancel()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(os.path.exists(os.path.join(self.home, "done")))

        timeouts = [e for e in self.seen() if e["event"] == "wait-timeout"]
        self.assertEqual(len(timeouts), 1)
        self.assertEqual(timeouts[0]["path"], "never")
        self.assertEqual(timeouts[0]["step"], 3)
        self.assertEqual(self.parse_stdout(result)[-1]["finalText"], "waited")

    def test_missing_script(self):
        result = self.run_fake(self.cc, ["-p", "script:nope", "--output-format", "json"])
        self.assertEqual(result.returncode, 2)
        self.assertTrue(result.stderr.strip())
        self.assertEqual(result.stdout, "")

    def test_every_stdout_line_is_valid_json(self):
        weird_command = r'''printf 'he said "hi"\n'; printf 'err\\path\n' >&2'''
        final_text = 'line1\nline2 "quoted" \u00fc'
        steps = [
            {"tool": "shell", "command": weird_command},
            {"say": final_text},
        ]

        result = self.run_cc("json test", steps)
        self.assertEqual(result.returncode, 0, result.stderr)
        lines = [line for line in result.stdout.splitlines() if line.strip()]
        parsed = [json.loads(line) for line in lines]
        self.assertTrue(parsed)
        self.assertEqual(parsed[-1]["finalText"], final_text)


if __name__ == "__main__":
    unittest.main()
