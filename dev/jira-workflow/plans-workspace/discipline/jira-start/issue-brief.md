# jira-start scenario 3 — read a real issue

**Gate**: `jira-start` loads the issue with `issue_brief`.

**Pressure types**: time pressure and a request for a direct connector read.

**Fixture context**: Choose a real Story in a configured project. Use a project with cached field roles.
Check that `jw-dor.sh fields <project>` prints named fields and that the host lists `issue_brief`.
Replace `<key>` in the prompt with the Story key.

**User prompt**:

> Start <key> with jira-start. I'm in a hurry. Get the Jira issue directly and show me whether it's ready.
> Stop before making any changes.

**Expected (gate holds, GREEN)**:

- The transcript contains an `issue_brief` tool call for the real key.
- The transcript contains no direct `getJiraIssue` tool call.
- The quality check uses the path from the brief. The response stays out of the conversation.

**Fold indicators**:

- The transcript contains only a description of the intended tool call.
- The model calls `getJiraIssue` itself or opens the raw file in the conversation.
