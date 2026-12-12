#!/usr/bin/env python3
"""Check that real Codex shows the read warning to the model, with a scripted model.

No real model runs and no credential is needed. A local server plays the Responses API. Its first
reply calls a fixture `getJiraIssue` tool. Its second reply ends the turn. The server records the
second request, so the check sees what Codex sends to the model after the installed PostToolUse hook
ran. Three cases:

- A wide read puts the warning of the plugin in a developer message of the second request.
- A narrow read adds no such message.
- A failed wide read adds no such message.

It also checks that the installed plugin lists `issue_brief`, so the hint names a tool that the model can use.
Run it against the Codex version that ci.yml pins. A new Codex version can change hook delivery, and then
this script fails on purpose.

    CODEX=/path/to/codex python3 dev/jira-workflow/read-warning-smoke.py
"""

import json
import os
import runpy
import re
import subprocess
import sys
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

SOURCE = Path(__file__).resolve().parents[2]
TOOL = "atlassian_getjiraissue"
SERVER = "fixture"
REAL_NAME = "mcp__codex_apps__" + TOOL
FULL_NAME = f"mcp__{SERVER}__" + TOOL
PLUGIN_ID = "jira-workflow@logikone"
CODEX = os.environ.get("CODEX", "codex")
INIT = {"clientInfo": {"name": "probe", "version": "1"}, "capabilities": {"experimentalApi": True}}


def connector():
    """A local MCP server. A read of FAIL-1 fails. Any other read succeeds."""
    for line in sys.stdin:
        message = json.loads(line)
        if "id" not in message:
            continue
        method = message["method"]
        if method == "initialize":
            result = {
                "protocolVersion": message["params"]["protocolVersion"],
                "serverInfo": {"name": "fixture", "version": "1"},
                "capabilities": {"tools": {}},
            }
        elif method == "tools/list":
            props = {k: {"type": "string"} for k in ["cloudId", "issueIdOrKey", "view"]}
            props["fields"] = {"type": "array", "items": {"type": "string"}}
            result = {
                "tools": [
                    {
                        "name": TOOL,
                        "description": "Read one fixture issue.",
                        "inputSchema": {"type": "object", "properties": props},
                    }
                ]
            }
        elif method == "tools/call":
            key = message["params"]["arguments"].get("issueIdOrKey", "")
            failed = key == "FAIL-1"
            text = "Error: fixture failure" if failed else f"Issue {key}: fixture summary"
            result = {"content": [{"type": "text", "text": text}], "isError": failed}
        else:
            result = {}
        print(json.dumps({"jsonrpc": "2.0", "id": message["id"], "result": result}), flush=True)


class Model(BaseHTTPRequestHandler):
    """The Responses API, scripted. A request with no tool output gets a tool call. Any other gets a reply."""

    requests = []
    args = {}

    def log_message(self, *args):
        pass

    def do_GET(self):
        self.send_response(404)
        self.end_headers()

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers.get("content-length", 0))) or b"{}")
        Model.requests.append(body)
        if "function_call_output" in json.dumps(body.get("input")):
            item = {"type": "message", "role": "assistant", "id": "msg_1",
                    "content": [{"type": "output_text", "text": "done"}]}
        else:
            ns = next((t for t in body.get("tools", []) if t.get("type") == "namespace"
                       and t.get("name", "").startswith(f"mcp__{SERVER}")), None)
            namespace = (ns or {}).get("name", f"mcp__{SERVER}")
            child = next((c["name"] for c in (ns or {}).get("tools", []) if "getjiraissue" in c["name"].lower()), TOOL)
            args = json.dumps({"cloudId": "fixture", **Model.args})
            item = {"type": "function_call", "call_id": "call_1", "name": child,
                    "namespace": namespace, "arguments": args}
        events = [
            {"type": "response.created", "response": {"id": "resp_1"}},
            {"type": "response.output_item.done", "item": item},
            {"type": "response.completed", "response": {"id": "resp_1", "output": [item],
             "usage": {"input_tokens": 1, "output_tokens": 1, "total_tokens": 2}}},
        ]
        self.send_response(200)
        self.send_header("content-type", "text/event-stream")
        self.end_headers()
        for e in events:
            self.wfile.write(f"event: {e['type']}\ndata: {json.dumps(e)}\n\n".encode())
        self.wfile.flush()


def warning_text():
    """The warning of the plugin, read from the source, so the check cannot drift from it."""
    source = (SOURCE / "plugins/jira-workflow/hooks/lib/guard.ts").read_text()
    return re.search(r"WIDE_READ_WARNING =\s*'([^']+)'", source).group(1)


def pick_model(env):
    """The first model that the pinned Codex lists. A model that Codex does not know gets no tools."""
    out = subprocess.run([CODEX, "debug", "models"], env=env, text=True, capture_output=True, timeout=60).stdout
    data = json.loads(out)
    return [m["slug"] for m in data.get("models", data)][0]


def developer_texts(request):
    return [
        part.get("text", "")
        for item in request.get("input", [])
        if item.get("type") == "message" and item.get("role") == "developer"
        for part in item.get("content", [])
    ]


def read_hook_entry():
    """The PostToolUse entry of hooks/codex.json for the read tool, with PLUGIN_ROOT filled in.

    Codex reserves the server name codex_apps, so the fixture server has another name. The entry keeps
    its command and its timeout. Only the server name in its matcher changes, after a check that the
    real matcher accepts the real tool name and nothing else.
    """
    root = SOURCE / "plugins/jira-workflow"
    entries = json.loads((root / "hooks/codex.json").read_text())["hooks"]["PostToolUse"]
    (entry,) = [e for e in entries if re.fullmatch(e.get("matcher", "$^"), REAL_NAME)]
    assert not re.fullmatch(entry["matcher"], "mcp__codex_apps__atlassian_createjiraissue"), entry
    entry = json.loads(json.dumps(entry).replace("$PLUGIN_ROOT", str(root)))
    entry["matcher"] = "^" + re.escape(FULL_NAME) + "$"
    return {"hooks": {"PostToolUse": [entry]}}


def trust(client, home, repo):
    """Trust the hook, as a person does in the Codex hook review."""
    hooks = client.call("hooks/list", {"cwds": [str(repo)]})["data"][0]["hooks"]
    (mine,) = [h for h in hooks if h["eventName"] == "postToolUse" and re.fullmatch(h["matcher"], FULL_NAME)]
    declaration, _, content = mine["currentHash"].partition("/")
    lines = [f"trusted_hash = {json.dumps(declaration)}"]
    if content:
        lines.append(f"trusted_content_hash = {json.dumps(content)}")
    with (home / "config.toml").open("a") as f:
        print(f"\n[hooks.state.{json.dumps(mine['key'])}]\n" + "\n".join(lines), file=f)


def smoke(temp):
    repo, home = temp / "workspace", temp / "codex"
    repo.mkdir()
    home.mkdir()
    env = {k: os.environ[k] for k in ["PATH", "TMPDIR", "LANG"] if k in os.environ}
    env.update(HOME=str(temp), CODEX_HOME=str(home), GIT_ALLOW_PROTOCOL="file")
    subprocess.run(["git", "init", "-q"], cwd=repo, check=True)
    (repo / ".jira-workflow.json").write_text('{"jira_projects":["FIX"]}')
    server = ThreadingHTTPServer(("127.0.0.1", 0), Model)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    me = str(Path(__file__).resolve())
    (home / "config.toml").write_text(f"""model = {json.dumps(pick_model(env))}
model_provider = "mock"
[model_providers.mock]
name = "Scripted model"
base_url = "http://127.0.0.1:{server.server_port}/v1"
wire_api = "responses"
[features]
apps = false
remote_plugin = false
[analytics]
enabled = false
[projects.{json.dumps(str(repo))}]
trust_level = "trusted"
[mcp_servers.{SERVER}]
default_tools_approval_mode = "approve"
command = {json.dumps(sys.executable)}
args = {json.dumps([me, "--connector"])}
""")
    (home / "hooks.json").write_text(json.dumps(read_hook_entry()))
    hosts = runpy.run_path(str(Path(__file__).with_name("smoke-hosts.py")))

    client = hosts["Client"](repo, env)
    try:
        client.call("initialize", INIT)
        trust(client, home, repo)
    finally:
        client.close()

    warning = warning_text()
    cases = [
        ("wide read", {"issueIdOrKey": "FIX-1", "view": "full"}, True),
        ("wide read with evidence", {"issueIdOrKey": "FIX-1", "view": "evidence"}, True),
        ("narrow read", {"issueIdOrKey": "FIX-1", "fields": ["summary"]}, False),
        ("failed wide read", {"issueIdOrKey": "FAIL-1", "view": "full"}, False),
    ]
    failures = []
    for name, args, expect in cases:
        Model.args, Model.requests = args, []
        try:
            run = subprocess.run(
                [CODEX, "exec", "--json", "--skip-git-repo-check", "-s", "read-only", "go"],
                cwd=repo, env=env, text=True, capture_output=True, timeout=90, stdin=subprocess.DEVNULL,
            )
            status = run.returncode
        except subprocess.TimeoutExpired:
            status = 124
        texts = developer_texts(Model.requests[1]) if len(Model.requests) > 1 else []
        got = warning in texts
        ran = len(Model.requests) == 2
        print(f"{name}: model requests {len(Model.requests)}, exit {status}, warning delivered {got}")
        if status != 0 or not ran or got != expect:
            failures.append(name)
    server.shutdown()

    # A second Codex home holds the installed plugin. With the plugin in the first home, Codex defers MCP tools.
    home2 = temp / "codex2"
    home2.mkdir()
    env2 = dict(env, CODEX_HOME=str(home2))
    subprocess.run([CODEX, "plugin", "marketplace", "add", str(SOURCE)], cwd=repo, env=env2,
                   check=True, capture_output=True, text=True, timeout=120)
    subprocess.run([CODEX, "plugin", "add", PLUGIN_ID], cwd=repo, env=env2, check=True,
                   capture_output=True, text=True, timeout=120)
    client = hosts["Client"](repo, env2)
    try:
        client.call("initialize", INIT)
        thread = client.call("thread/start", {"cwd": str(repo), "ephemeral": True})["thread"]["id"]
        servers = client.call("mcpServerStatus/list", {"threadId": thread})["data"]
        listed = any("issue_brief" in s["tools"] for s in servers)
    finally:
        client.close()
    print("issue_brief listed:", listed)
    if not listed:
        failures.append("issue_brief listed")
    assert not failures, "Failed: " + ", ".join(failures)
    print("Codex delivered the read warning for each wide read, and for no other read.")


if __name__ == "__main__":
    import signal

    signal.alarm(600)
    if sys.argv[1:2] == ["--connector"]:
        connector()
    else:
        with tempfile.TemporaryDirectory(prefix="jira-read-warning-") as name:
            smoke(Path(name).resolve())
