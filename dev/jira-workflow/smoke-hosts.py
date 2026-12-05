#!/usr/bin/env python3
"""Install the marketplace in temporary host profiles and exercise the installed plugin."""

import json
import os
import subprocess
import tempfile
import time
from pathlib import Path

SOURCE = Path(__file__).resolve().parents[2]
PLUGIN = "jira-workflow"
PLUGIN_ID = PLUGIN + "@logikone"
JIRA_TOOLS = {
    "issue_types",
    "review_fetch",
    "similar_issues",
    "parent_candidates",
    "chain_context",
    "superseded_scan",
    "issue_brief",
}


def run(args, cwd, env=None, data=None):
    return subprocess.run(
        args,
        cwd=cwd,
        env=env,
        input=data,
        text=True,
        check=True,
        stdout=subprocess.PIPE,
        timeout=120,
    ).stdout


class Client:
    def __init__(self, repo, env):
        self.seq = 0
        self.proc = subprocess.Popen(
            ["codex", "app-server"],
            cwd=repo,
            env=env,
            text=True,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            bufsize=1,
        )

    def call(self, method, params):
        self.seq += 1
        message = {"id": self.seq, "method": method, "params": params}
        self.proc.stdin.write(json.dumps(message) + "\n")
        self.proc.stdin.flush()
        for line in self.proc.stdout:
            response = json.loads(line)
            if response.get("id") == self.seq:
                if "error" in response:
                    raise RuntimeError(response["error"])
                return response["result"]
        raise RuntimeError(f"Codex closed while handling {method}")

    def close(self):
        self.proc.stdin.close()
        try:
            self.proc.wait(timeout=6)
        except subprocess.TimeoutExpired:
            self.proc.terminate()
            self.proc.wait(timeout=6)


def hook(script, root, repo, env, payload):
    output = run(
        ["bash", root / "hooks/scripts" / script], repo, env, json.dumps(payload)
    )
    return json.loads(output) if output else {}


def verify_files(root, repo, codex):
    skills = list((root / "skills").glob("*/SKILL.md"))
    assert len(skills) == 19
    env = os.environ.copy()
    env.pop("CLAUDE_PLUGIN_ROOT", None)
    for branch, expected in (("feat/PROJ-42", "PROJ-42"), ("feature/search", None)):
        run(["git", "switch", "-C", branch, "main"], repo)
        key = json.loads(run(["bash", root / "scripts/jw-context.sh"], repo, env))
        assert key["branch_key"] == expected, key
        assert (
            run(
                ["bash", root / "scripts/jw-config.sh", "resolve-project"], repo, env
            ).strip()
            == "PROJ"
        )
    if codex:
        data = repo.parent / "hook state"
        henv = dict(env, PLUGIN_ROOT=str(root), PLUGIN_DATA=str(data))
        payload = {"session_id": "fixture-session", "cwd": str(repo)}
        start = hook("session-start.sh", root, repo, henv, payload)
        assert "feature/search" in start["hookSpecificOutput"]["additionalContext"]
        assert list(data.glob("worktrees/*/state-fixture-session"))
        assert not (repo / ".git/jira-workflow").exists()
        run(["git", "switch", "-C", "feat/PROJ-72"], repo)
        changed = hook("context-monitor.sh", root, repo, henv, payload)
        assert "PROJ-72" in changed["hookSpecificOutput"]["additionalContext"]
        assert "suppressOutput" not in changed
        for response in [
            {"stdout": "[feat/PROJ-72 123abc] fixture", "stderr": ""},
            {"output": "[feat/PROJ-72 123abc] fixture"},
            "[feat/PROJ-72 123abc] fixture",
        ]:
            event = dict(
                payload,
                tool_name="Bash",
                tool_input={"command": "git commit -m fixture"},
                tool_response=response,
            )
            warning = hook("commit-validator.sh", root, repo, henv, event)
            assert "Jira-Issue: PROJ-72" in warning["systemMessage"]
        run(
            [
                "git",
                "commit",
                "--allow-empty",
                "-qm",
                "fixture",
                "-m",
                "Jira-Issue: PROJ-72",
            ],
            repo,
        )
        assert not hook("commit-validator.sh", root, repo, henv, event)
    for skill in skills:
        assert (skill.parent / "../../references/hosts.md").is_file()


def smoke(temp):
    repo = temp / "workspace"
    repo.mkdir()
    run(["git", "init", "-q", "-b", "main"], repo)
    (repo / ".jira-workflow.json").write_text('{"jira_projects":["PROJ"]}')
    run(["git", "config", "core.hooksPath", "/dev/null"], repo)
    run(["git", "config", "commit.gpgsign", "false"], repo)
    run(["git", "config", "user.name", "Fixture"], repo)
    run(["git", "config", "user.email", "fixture@example.invalid"], repo)
    run(["git", "add", "-f", ".jira-workflow.json"], repo)
    run(["git", "commit", "-qm", "fixture"], repo)
    codex_home, claude_home = temp / "codex", temp / "claude"
    codex_home.mkdir()
    claude_home.mkdir()
    cenv = dict(os.environ, CODEX_HOME=str(codex_home))
    aenv = dict(os.environ, CLAUDE_CONFIG_DIR=str(claude_home))
    (codex_home / "config.toml").write_text(
        f'[projects.{json.dumps(str(repo))}]\ntrust_level = "trusted"\n'
    )
    run(["claude", "plugin", "marketplace", "add", SOURCE], repo, aenv)
    run(["claude", "plugin", "install", PLUGIN_ID], repo, aenv)
    details = run(["claude", "plugin", "details", PLUGIN_ID], repo, aenv)
    assert "jira-context-analyzer" in details and "jira-find" in details
    run(["codex", "plugin", "marketplace", "add", SOURCE], repo, cenv)
    run(["codex", "plugin", "add", PLUGIN_ID], repo, cenv)
    for home in [codex_home, claude_home]:
        run(["git", "switch", "main"], repo)
        (root,) = (home / "plugins/cache/logikone/jira-workflow").iterdir()
        verify_files(root, repo, codex=home == codex_home)
    client = Client(repo, cenv)
    try:
        client.call(
            "initialize",
            {
                "clientInfo": {"name": "jira-workflow-test", "version": "1"},
                "capabilities": {"experimentalApi": True},
            },
        )
        skills = client.call("skills/list", {"cwds": [str(repo)]})
        assert "jira-find" in json.dumps(skills), "Codex skill discovery failed"
        thread = client.call("thread/start", {"cwd": str(repo), "ephemeral": False})
        tid = thread["thread"]["id"]
        client.call("thread/inject_items", {"threadId":tid,"items":[{"type":"message","role":"user",
            "content":[{"type":"input_text","text":"Jira scheduler release fixture."}]}]})
        for _ in range(20):
            statuses = client.call("mcpServerStatus/list", {"threadId": tid})
            if any(s["tools"] for s in statuses["data"]):
                break
            time.sleep(0.2)
        server = next(
            (s for s in statuses["data"] if JIRA_TOOLS <= set(s["tools"])), None
        )
        assert server, f"No Jira server with all tools: {statuses}"

        def call(name, args):
            result = client.call(
                "mcpServer/tool/call",
                {
                    "threadId": tid,
                    "server": server["name"],
                    "tool": name,
                    "arguments": args,
                },
            )
            assert not result.get("isError"), result
            return json.loads(result["content"][0]["text"])

        request = call(
            "issue_types",
            {
                "project": "PROJ",
                "cloud_id": "fixture",
                "validate_create": "Story",
                "thread": tid,
            },
        )
        assert request["status"] == "needs_atlassian", request
        decision = call(
            "issue_types",
            {
                "bridge": {
                    "token": request["token"],
                    "result": {
                        "issueTypes": [
                            {
                                "id": "1",
                                "name": "Story",
                                "hierarchyLevel": 0,
                                "subtask": False,
                            }
                        ]
                    },
                }
            },
        )
        assert decision["decision"] == "allow", decision
        reminder = call(
            "session_schedule",
            {
                "action": "create",
                "thread": tid,
                "skill": "standup",
                "project": "PROJ",
                "cron": "* * * * *",
                "once": True,
            },
        )
        deadline = time.monotonic() + 85
        while time.monotonic() < deadline:
            pending = call("session_schedule", {"action": "list", "thread": tid})
            if not pending:
                break
            assert not pending[0]["error"], pending
            time.sleep(1)
        else:
            raise AssertionError(f"Codex did not queue reminder {reminder['id']}")
        print(
            "Both hosts installed all 19 skills. Codex discovered the Jira tools and validated a create through the bridge and delivered a reminder to its queue."
        )
    finally:
        client.close()


if __name__ == "__main__":
    import signal

    signal.alarm(150)
    with tempfile.TemporaryDirectory(
        prefix="jira-hosts-", ignore_cleanup_errors=True
    ) as name:
        smoke(Path(name).resolve())
