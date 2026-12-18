# Shared Agent Instructions

Read repository instructions and current state first, including `AGENTS.local.md` when present. Keep that file out of quotes, commits, and tracked ignore rules. Use `rg` for search and preserve unrelated work.

## Work

- Treat questions and reviews as read-only. Complete authorized, reversible work. Ask before an unapproved external write, hard-to-reverse action, meaningful cost, or material scope change.
- Keep the diff focused. Inspect it and verify the normal entry point with the narrowest adequate check. Prefer existing tests. Add coverage when requested or needed for changed behavior or an uncovered regression. Follow repository requirements for broader checks.
- Bound concurrency, time, and spend for heavy jobs. Test a small case first, save resumable progress, and continue independent work if blocked. Report outcomes and blockers.

## Git and local tools

- Commit, push, or publish a PR only when authorized. Use imperative Conventional Commits without AI attribution. Follow repository delivery conventions. Check the diff and tests before pushing, open requested PRs promptly, and verify the published target.
- Before editing a PR body, fetch the live body. Change only the requested text and re-read the result.
- Create worktrees only with `git wt new <branch> [<base>]` (git-twig), which prints the path, and remove them with `git wt rm <path>`. This overrides worktree steps in skills and plugins. Never run `git worktree add` directly.
- Edit shared skills in the jkomyno/skills corpus or private overlay under its authoring rules. Use `mbx clean` for mbx-managed Rust workspaces. Never run `cargo clean` there or delete `target/` directly.

## Keyshroud

- Use Keyshroud for shell credentials. Discover names with `keyshroud env`, then use `keyshroud run --only NAME -- <command>`. For project refs, run `keyshroud run --no-auth --refs .env.refs --only NAME -- <command>` from its directory. Separate multiple names with commas.
- Handle names and references only. Never read plaintext secrets, dump the environment, or use `keyshroud get`, `keyshroud env --shell`, `keyshroud inject`, or `keyshroud run --no-mask`. Keep raw secrets out of chats, agent environments, arguments, logs, and readable files.
- Identify missing or out-of-scope credentials. Let the user enter them in their terminal or a masked Keyshroud dialog and approve Touch ID. Respect cancellation.
