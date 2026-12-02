# M11: local MCP server (DRAFT)

Goal: let the owner's coding agents (Claude Code, Codex, Copilot CLI, Cursor) ask the app what a human reviewer would: the review inbox, a PR's threads and checks, who changed a line and in which PR. Read-only, local, through the accounts gh already has.
Branches: `feat/mcp-helper`, `feat/mcp-tools`. Skills: `github-api`, `git-cli`, a new `mcp` skill.

## Why now

- **Every agent the owner might use speaks MCP:**
  - [Claude Code](https://code.claude.com/docs/en/mcp) and [Codex](https://developers.openai.com/codex/mcp);
  - Copilot, on every surface ([docs](https://docs.github.com/en/copilot/concepts/customizations/mcp));
  - Cursor/Grok Build;
  - Xcode 27, through plug-ins.

  The MCP spec of 2026-07-28 is stateless and reports about 0.5B SDK downloads a month ([blog](https://blog.modelcontextprotocol.io/posts/2026-07-28/)).
- **Works with ad-hoc builds.** It's the one agent integration that needs no Team ID. App Intents, widgets and Siri need team signing.
- **Unique data.** GitHub's own MCP server covers the API. Blame with the PR behind each line, `-L` line history and a review inbox across accounts are what this app adds.

## Design

- **Transport.** A small command-line helper inside the app bundle (`Contents/MacOS/agui-mcp`) speaking MCP over stdio. Agents launch it with a config line. There's no network listener, so other users and processes can't reach it. It reads the same linked repositories and calls the GitHub API with tokens from gh, exactly like the app (shared modules).
- **Tools, read-only:**
  - `review_inbox(account?)`;
  - `pull_request(owner, name, number)`, with description, threads, checks and files;
  - `blame_line(path, line)`, with the commit and PR;
  - `file_history(path, start_line?, end_line?)`;
  - `check_log(owner, name, job_id)`, the tail only;
  - `open_in_app(url)`, which opens an `another-git-ui://` link for the human.
- **Safety.**
  - Results mark GitHub text as untrusted. A 2025 prompt-injection attack hijacked an agent through GitHub's MCP server ([write-up](https://invariantlabs.ai/blog/mcp-github-vulnerability)).
  - No write tools. Tokens never appear in results or logs.
  - Repositories are limited to those linked in the app, and each call is logged with its name only.

## Steps

1. [ ] Helper target in `project.yml` and a JSON-RPC/stdio core: hand-written, or the official Swift MCP SDK pinned `exact:` if the owner approves the dependency.
   → verify: protocol tests with recorded `initialize`/`tools/list`/`tools/call` exchanges
2. [ ] The six tools on the existing AppState/GitEngine/GitHubAPI code.
   → verify: tool tests with fakes; output stays under a size cap
3. [ ] Settings ▸ Agents shows the config snippet for Claude Code, Codex and Copilot CLI, with a copy button. It doesn't edit their config files.
   → verify: snapshot; real run where Claude Code lists the tools and answers "who changed line 40 of RootView.swift" in this repo
4. [ ] README section and a `mcp` skill.

## Done when

A coding agent on this Mac, configured with the snippet, can list the owner's review requests and explain any line's PR in this repo, read-only.

## Open questions

- stdio helper (recommended) or a loopback server in the running app?
- Hand-written JSON-RPC (no dependency) or the official SDK?
