# Shared Agent Instructions

Shared defaults for coding agents. Read applicable repository instructions and current state before editing. Use `rg` for search and preserve unrelated work.

## Work

- Treat questions and reviews as read-only. Carry clearly authorized, reversible changes through to the requested outcome. Ask before an unapproved external write, hard-to-reverse action, meaningful cost, or material scope change. A request that names the action and target is authorization.
- Make the smallest coherent change and inspect the final diff and worktree. Finish independent work when blocked. Lead with the result and report meaningful milestones, risks, or exact blockers in plain language.
- Use the narrowest checks that exercise the real entry point in the relevant environment. Prefer existing tests. Add tests only for changed behavior, regressions, or affected public contracts that lack coverage, unless the repository requires more. Run the full suite when required by the repository or warranted by cross-cutting risk.
- For long or resource-heavy jobs, bound concurrency, runtime, and spend. Save resumable progress and run a cheap representative check before scaling up.

## Git and pull requests

- Commit only for an explicit commit, push, or PR request. Use small, imperative Conventional Commits and omit AI attribution from commits, PRs, and code.
- Follow repository delivery conventions and the user's requested target. Review the diff and run relevant checks before pushing. When a PR is requested, publish its branch and open the PR immediately. Verify the requested branch, PR, release, or deployment after publishing.
- Fetch the live PR body before editing, patch only the requested text, then re-read and verify the diff.

## Local context

- Read `AGENTS.local.md` when present. Never quote it, commit it, or add it to tracked ignore files.
- Edit shared skills in the jkomyno/skills corpus or private overlay. Follow that repository's authoring rules.
- Use `mbx clean` for an mbx-managed Rust workspace. Never run `cargo clean` or delete its `target/` directly. See `docs/maintenance.md` in the dotfiles repository for cache maintenance.

## Keyshroud

- Use Keyshroud by default for shell credentials. Discover wired names with `keyshroud env` and pass only the required names with `keyshroud run --only NAME -- <command>`. Separate multiple names with commas. For project `.env.refs`, run `keyshroud run --no-auth --refs .env.refs --only NAME -- <command>` from its directory.
- Handle names and references only. Never read plaintext credentials from `.env` or Keychain, dump the environment, or use `keyshroud get`, `keyshroud env --shell`, `keyshroud inject`, or `keyshroud run --no-mask`. Keep raw values out of chats, agent environments, arguments, logs, and files the agent can read.
- Name any missing or out-of-scope credential the user needs to supply. Let them enter credentials in their terminal or a masked Keyshroud dialog. Ask for Touch ID approval when prompted and respect cancellation.
