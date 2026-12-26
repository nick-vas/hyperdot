#!/usr/bin/env python3
"""Checks the comparison's setup without a paid session (README.md, "Before any paid session").

Runs the harness's own Claude Code solver in its own strict sandbox, once per arm, against a stand-in for the model that
sends fixed tool calls. Fails unless the plugin's skills arrive with their descriptions in the plugin arm only, both arms
get the same tools, the kit's `test` runs, its hooks answer and Godot can take a picture.

    python standin.py run <model> <task>     from the harness's folder, in its virtual environment
"""

import http.server
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
from pathlib import Path

PORT = 9911
OUT = Path("/run/gamedevbench-output")
BROKEN = "extends Node\nfunc _ready():\n\tundefined_call(\n"


def steps(plugin):
    shot = "timeout 60 godot --path . --quit-after 1 --write-movie standin.png 2>&1 | tail -3; ls standin*.png && rm standin*"
    found = [("Bash", {"command": shot, "description": "picture"})]
    # A picture of over 1 MB, which reaches the harness as one message.
    noise = ("import struct, zlib, os; n = 700; row = lambda: b'\\0' + os.urandom(3 * n); "
             "part = lambda k, d: struct.pack('>I', len(d)) + k + d + struct.pack('>I', zlib.crc32(k + d)); "
             "open('/tmp/noise.png', 'wb').write(b'\\x89PNG\\r\\n\\x1a\\n' + part(b'IHDR', struct.pack('>IIBBBBB', n, n, 8, 2, 0, 0, 0)) "
             "+ part(b'IDAT', zlib.compress(b''.join(row() for _ in range(n)))) + part(b'IEND', b''))")
    found.append(("Bash", {"command": f'python3 -c "{noise}"', "description": "large picture"}))
    found.append(("Read", {"file_path": "/tmp/noise.png"}))
    if plugin:
        kit = "pwsh -NoProfile -File /run/gdb-plugin/ci/godot/hyperdot.ps1 test -Json -Quiet 2>/dev/null"
        found.append(("Bash", {"command": kit, "description": "kit"}))
    found.append(("Write", {"file_path": "/workspace/standin_broken.gd", "content": BROKEN}))
    return found


class Model(http.server.BaseHTTPRequestHandler):
    calls = []
    sent = 0

    def log_message(self, *_):
        pass

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers.get("content-length", 0))) or "{}")
        if "count_tokens" in self.path:
            data = b'{"input_tokens":10}'
            self.send_response(200)
            self.send_header("content-type", "application/json")
            self.send_header("content-length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return
        main = any(tool.get("name") == "Bash" for tool in body.get("tools") or [])
        if main:
            with open(OUT / "requests.jsonl", "a", encoding="utf-8") as log:
                log.write(json.dumps(body) + "\n")
        if main and Model.sent < len(Model.calls):
            name, arguments = Model.calls[Model.sent]
            Model.sent += 1
            block = {"type": "tool_use", "id": f"toolu_{Model.sent}", "name": name, "input": {}}
            delta = {"type": "input_json_delta", "partial_json": json.dumps(arguments)}
            stop = "tool_use"
        else:
            block = {"type": "text", "text": ""}
            delta = {"type": "text_delta", "text": "Done."}
            stop = "end_turn"
        usage = {"input_tokens": 1, "output_tokens": 1}
        message = {"id": f"msg_{Model.sent}", "type": "message", "role": "assistant", "model": body.get("model"),
                   "content": [], "stop_reason": None, "stop_sequence": None, "usage": usage}
        events = [("message_start", {"message": message}),
                  ("content_block_start", {"index": 0, "content_block": block}),
                  ("content_block_delta", {"index": 0, "delta": delta}),
                  ("content_block_stop", {"index": 0}),
                  ("message_delta", {"delta": {"stop_reason": stop, "stop_sequence": None}, "usage": {"output_tokens": 1}}),
                  ("message_stop", {})]
        self.send_response(200)
        self.send_header("content-type", "text/event-stream")
        self.end_headers()
        for kind, data in events:
            self.wfile.write(f"event: {kind}\ndata: {json.dumps({'type': kind, **data})}\n\n".encode())
        self.close_connection = True


def inside(model):
    """In the sandbox: the stand-in model, and the harness's real solver talking to it."""
    Model.calls = steps(os.environ.get("GDB_PLUGIN") == "1")
    server = http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Model)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    os.environ.update(ANTHROPIC_BASE_URL=f"http://127.0.0.1:{PORT}", ANTHROPIC_API_KEY="stand-in",
                      NO_PROXY="127.0.0.1", no_proxy="127.0.0.1")
    from gamedevbench.src.claude_code_solver import ClaudeCodeSolver

    result = ClaudeCodeSolver(timeout_seconds=300, model=model, effort="high", use_runtime_video=True).solve_task()
    (OUT / "result.json").write_text(json.dumps(result.to_dict()), encoding="utf-8")


def session(model, task, plugin):
    from gamedevbench.src import confinement

    root = Path(tempfile.mkdtemp(prefix="gdb-standin-"))
    for name in ("home", "out", "proxy"):
        (root / name).mkdir()
    hidden = shutil.ignore_patterns("test*", ".*", "*.md", "*.log")
    shutil.copytree(Path("tasks") / task, root / "work", ignore=hidden)
    godot = os.environ["GODOT_EXEC_PATH"]
    subprocess.run([godot, "--headless", "--import", "--quit", "--path", str(root / "work")], capture_output=True, timeout=300)
    shutil.copy2(__file__, root / "out" / "standin.py")
    os.environ["GDB_PLUGIN"] = "1" if plugin else "0"
    command = confinement.build_bwrap_command(
        agent="claude-code", workspace=root / "work", private_home=root / "home", output_dir=root / "out",
        proxy_dir=root / "proxy", worker_config=root / "out" / "c", worker_output=root / "out" / "r",
        use_private_display=True, godot_path=godot,
        inner_command=[sys.executable, str(OUT / "standin.py"), "inside", model])
    with confinement.ProviderProxy(root / "proxy" / "provider.sock", ("docs.godotengine.org",)):
        done = subprocess.run(command, capture_output=True, text=True, timeout=400)
    log = root / "out" / "requests.jsonl"
    if not log.is_file():
        raise SystemExit(f"The session never reached the model:\n{done.stdout[-3000:]}\n{done.stderr[-3000:]}")
    requests = [json.loads(line) for line in log.read_text(encoding="utf-8").splitlines()]
    result = json.loads((root / "out" / "result.json").read_text(encoding="utf-8"))
    shutil.rmtree(root, ignore_errors=True)
    return requests, result


def text_of(request):
    found = []
    for message in request["messages"]:
        content = message["content"] if isinstance(message["content"], list) else [{"text": message["content"]}]
        for block in content:
            inner = block.get("content")
            found.append(block.get("text") or (inner if isinstance(inner, str) else json.dumps(inner or "")))
    return "\n".join(found)


def main(model, task):
    failures = []

    def check(ok, what):
        print(("ok   " if ok else "FAIL ") + what)
        if not ok:
            failures.append(what)

    tools = {}
    for plugin in (False, True):
        arm = "plugin" if plugin else "plain"
        requests, result = session(model, task, plugin)
        first, last = text_of(requests[0]), text_of(requests[-1])
        tools[arm] = requests[0]["tools"]
        skills = re.findall(r"^- hyperdot:([\w-]+)(: .{20,})?", first, re.M)
        check(result["success"], f"{arm}: the session ended normally")
        usage = result.get("token_usage") or {}
        check(result.get("cost_usd", 0) > 0 and usage.get("total_tokens", 0) > 0, f"{arm}: the session's cost and tokens are reported")
        check(requests[0]["model"] == model, f"{arm}: the model asked for is {model}")
        check("standin00000000.png" in last, f"{arm}: Godot took a picture")
        if plugin:
            check(len(skills) > 50 and all(text for _, text in skills), f"plugin: {len(skills)} skills and subagents, each with its description")
            check(bool(re.search(r'\\?"command\\?": \\?"test\\?",\s*(\\n)?\s*\\?"ok\\?": true', last)), "plugin: the kit's test runs and passes")
            check("standin_broken.gd after your edit" in last, "plugin: the edit hook reports the broken script")
            check("Stop hook feedback" in last, "plugin: the Stop hook asks for a test run")
        else:
            check(not skills and "yperdot" not in last, "plain: nothing of the plugin")
    check(tools["plain"] == tools["plugin"], "both arms have the same tools, word for word")
    if failures:
        raise SystemExit(f"{len(failures)} failed")


if __name__ == "__main__":
    if sys.argv[1] == "inside":
        inside(sys.argv[2])
    else:
        sys.path.insert(0, os.getcwd())
        main(sys.argv[2], sys.argv[3])
