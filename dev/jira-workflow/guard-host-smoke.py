#!/usr/bin/env python3
"""Test the installed Codex guard with fixture-driven dispatch to a local MCP server."""

import json
import os
import re
import runpy
import subprocess
import sys
import tempfile
from pathlib import Path

HOSTS = runpy.run_path(str(Path(__file__).with_name("smoke-hosts.py")))
SOURCE = HOSTS["SOURCE"]
TOOL = "atlassian_createjiraissue"
CLIENT_INFO = {
    "clientInfo": {"name": "guard-test", "version": "1"},
    "capabilities": {"experimentalApi": True},
}


def connector(log):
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
            result = {
                "tools": [
                    {
                        "name": TOOL,
                        "description": "Record one test issue in a local file.",
                        "inputSchema": {
                            "type": "object",
                            "properties": {
                                key: {"type": "string"}
                                for key in [
                                    "cloudId",
                                    "projectKey",
                                    "issueType",
                                    "summary",
                                ]
                            },
                        },
                    }
                ]
            }
        elif method == "tools/call":
            assert message["params"]["name"] == TOOL
            with log.open("a") as out:
                print(json.dumps(message["params"]["arguments"]), file=out)
            result = {
                "content": [{"type": "text", "text": "Created FIX-1 in the fixture."}]
            }
        else:
            result = {}
        print(
            json.dumps({"jsonrpc": "2.0", "id": message["id"], "result": result}),
            flush=True,
        )


def find_guard(client, repo):
    hooks = client.call("hooks/list", {"cwds": [str(repo)]})["data"][0]["hooks"]
    (guard,) = [
        h
        for h in hooks
        if h["pluginId"] == HOSTS["PLUGIN_ID"] and h["eventName"] == "preToolUse"
    ]
    assert guard["enabled"] and re.fullmatch(
        guard["matcher"], "mcp__codex_apps__" + TOOL
    ), guard
    return guard


def smoke(temp):
    repo, home = temp / "workspace", temp / "codex"
    repo.mkdir()
    home.mkdir()
    env = {k: os.environ[k] for k in ["PATH", "TMPDIR", "LANG"] if k in os.environ}
    env.update(
        HOME=str(temp),
        CODEX_HOME=str(home),
        GIT_ALLOW_PROTOCOL="file",
        HTTP_PROXY="http://127.0.0.1:1",
        HTTPS_PROXY="http://127.0.0.1:1",
        ALL_PROXY="http://127.0.0.1:1",
        NO_PROXY="127.0.0.1,localhost",
    )

    def run(cmd):
        return subprocess.run(
            cmd,
            cwd=repo,
            env=env,
            text=True,
            check=True,
            timeout=45,
            stdout=subprocess.PIPE,
        ).stdout

    run(["git", "init", "-q"])
    (repo / ".jira-workflow.json").write_text('{"jira_projects":["FIX"]}')
    config = home / "config.toml"
    config.write_text(f"""model_provider = "fixture"
chatgpt_base_url = "http://127.0.0.1:1"
[model_providers.fixture]
name = "Offline guard test"
base_url = "http://127.0.0.1:1/v1"
wire_api = "responses"
[features]
apps = false
remote_plugin = false
[analytics]
enabled = false
[projects.{json.dumps(str(repo))}]
trust_level = "trusted"
[mcp_servers.jira_fixture]
command = {json.dumps(sys.executable)}
args = {json.dumps([str(Path(__file__).resolve()), "--connector", str(temp / "calls")])}
""")
    run(["codex", "plugin", "marketplace", "add", SOURCE])
    run(["codex", "plugin", "add", HOSTS["PLUGIN_ID"]])
    client = HOSTS["Client"](repo, env)
    try:
        client.call("initialize", CLIENT_INFO)
        guard = find_guard(client, repo)
        declaration, content = guard["currentHash"].split("/")
        with config.open("a") as f:
            print(
                f"\n[hooks.state.{json.dumps(guard['key'])}]\ntrusted_hash = {json.dumps(declaration)}\ntrusted_content_hash = {json.dumps(content)}",
                file=f,
            )
    finally:
        client.close()

    client = HOSTS["Client"](repo, env)
    try:
        client.call("initialize", CLIENT_INFO)
        guard = find_guard(client, repo)
        assert guard["trustStatus"] == "trusted", guard
        (root,) = (home / "plugins/cache/logikone/jira-workflow").iterdir()
        assert Path(guard["sourcePath"]).resolve().is_relative_to(root.resolve()), guard
        thread = client.call("thread/start", {"cwd": str(repo), "ephemeral": True})[
            "thread"
        ]["id"]
        servers = client.call("mcpServerStatus/list", {"threadId": thread})["data"]
        assert any(
            s["name"] == "jira_fixture" and TOOL in s["tools"] for s in servers
        ), servers
        run(
            [
                "bash",
                root / "scripts/jw-cache.sh",
                "issue-types",
                "put",
                "FIX",
                '[{"id":"1","name":"Story","subtask":false}]',
                "--site",
                "fixture",
            ]
        )
        log = temp / "calls"

        def fixture_create(args):
            event = {
                "tool_name": "mcp__codex_apps__" + TOOL,
                "tool_input": args,
                "hook_event_name": "PreToolUse",
                "session_id": thread,
                "cwd": str(repo),
            }
            result = subprocess.run(
                ["sh", "-c", guard["command"]],
                cwd=repo,
                env=dict(env, PLUGIN_ROOT=str(root)),
                input=json.dumps(event),
                capture_output=True,
                text=True,
                check=True,
                timeout=15,
            )
            verdict = json.loads(result.stdout)
            if (
                verdict.get("hookSpecificOutput", {}).get("permissionDecision")
                != "deny"
            ):
                result = client.call(
                    "mcpServer/tool/call",
                    {
                        "threadId": thread,
                        "server": "jira_fixture",
                        "tool": TOOL,
                        "arguments": args,
                    },
                )
                assert not result.get("isError"), result
            return verdict

        valid = {
            "projectKey": "FIX",
            "cloudId": "fixture",
            "issueType": "Story",
            "summary": "Local guard test",
        }
        denied = fixture_create(dict(valid, issueType="Missing"))["hookSpecificOutput"]
        assert (
            denied["permissionDecision"] == "deny"
            and denied["hookEventName"] == "PreToolUse"
        ), denied
        assert not log.exists(), "The invalid issue reached the connector"
        assert fixture_create(valid) == {}
        assert [json.loads(line) for line in log.read_text().splitlines()] == [valid]
        print(
            "Codex trusted the installed create guard. The fixture forwarded only the valid Story to its local MCP server."
        )
    finally:
        client.close()


if __name__ == "__main__":
    import signal

    signal.alarm(120)
    if sys.argv[1:2] == ["--connector"]:
        connector(Path(sys.argv[2]))
    else:
        with tempfile.TemporaryDirectory(prefix="jira-guard-") as name:
            smoke(Path(name).resolve())
