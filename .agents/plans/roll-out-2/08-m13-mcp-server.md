# M13: local MCP server (DRAFT)

Goal: let the owner's coding agents (Claude Code, Codex, Copilot CLI, Cursor) ask the app what a human reviewer would: what's up next, a PR's threads and checks, who changed a line and in which PR, when a change happened. Read-only, local, using the accounts gh already has.
Branches: `feat/mcp-helper`, `feat/mcp-tools`. Skills: `github-api`, `git-cli`, and a new `mcp` skill. Uses M8's search and M9's Up Next.

## Why now

- **Every agent the owner might use speaks MCP:**
  - [Claude Code](https://code.claude.com/docs/en/mcp) and [Codex](https://developers.openai.com/codex/mcp);
  - Copilot, on every surface ([docs](https://docs.github.com/en/copilot/concepts/customizations/mcp));
  - Cursor and Grok Build;
  - Xcode 27, through plug-ins.

  The MCP spec of 2026-07-28 is stateless and reports about 0.5B SDK downloads a month ([blog](https://blog.modelcontextprotocol.io/posts/2026-07-28/)).
- **The rival ships one.** GitLens offers the GitKraken MCP server in its free Community tier ([README](https://github.com/gitkraken/vscode-gitlens#readme), 2026-12-03).
- **It works in ad-hoc builds.** It's the one agent integration that needs no Team ID; App Intents, widgets and Siri need team signing.
- **Unique data.** GitHub's own MCP server covers the API. Blame with the PR behind each line, `-L` line history, history search and a ranked inbox across accounts are what this app adds.

## Design

- **Transport.** A small command-line helper inside the app bundle (`Contents/MacOS/agui-mcp`) speaks MCP over stdio, and agents start it from a config line.
  - There's no network listener, so other users and processes can't reach it.
  - It reads the same linked repositories and calls the GitHub API with tokens from gh, exactly like the app, through the shared modules.
- **Tools, read-only:**
  - `review_inbox(account?)` and `up_next(account?)`;
  - `pull_request(owner, name, number)`: description, threads, checks and files;
  - `blame_line(path, line)`: the commit and the PR;
  - `file_history(path, start_line?, end_line?)`;
  - `search_history(repository, query)`: M8's qualifiers;
  - `check_log(owner, name, job_id)`: the tail only;
  - `open_in_app(url)`: opens an `another-git-ui://` link for the person at the Mac.
- **Safety.**
  - Results mark GitHub text as untrusted. In 2025, a prompt injection hijacked an agent through GitHub's MCP server ([write-up](https://invariantlabs.ai/blog/mcp-github-vulnerability)).
  - No write tools. Tokens never appear in results or logs.
  - Only repositories linked in the app are reachable, and each call is logged by tool name only.

## Steps

1. [ ] The helper target in `project.yml`, and a JSON-RPC core over stdio: hand-written, or the official Swift MCP SDK pinned `exact:` if the owner approves the dependency (overview decision 8).
   → verify: protocol tests with recorded `initialize`, `tools/list` and `tools/call` exchanges
2. [ ] The eight tools, built on the existing AppState, GitEngine and GitHubAPI code.
   → verify: tool tests with fakes; every result stays under a size cap
3. [ ] Settings ▸ Agents shows the config for Claude Code, Codex and Copilot CLI, with a copy button. The app doesn't edit their config files.
   → verify: a snapshot; a real run where Claude Code lists the tools and answers "who changed line 40 of RootView.swift, and in which PR?" in this repo
4. [ ] A README section, and the `mcp` skill.

## Done when

A coding agent on this Mac, set up from the snippet, can list the owner's next PRs, search this repo's history and explain any line's PR, all read-only.

## Open questions

- A stdio helper (recommended) or a loopback server in the running app?
- Hand-written JSON-RPC (no dependency) or the official SDK?
