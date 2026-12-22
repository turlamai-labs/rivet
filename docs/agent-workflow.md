# Agent workflow

**English** · This page holds the process an agent follows in this
repository. Root `AGENTS.md` keeps only the pointers and the invariants.

## Policy discovery at each slice

Before starting the next bounded slice:

1. Refresh remote state (fast-forward only) and re-read root `AGENTS.md`.
2. Re-read the current [family delivery standard](https://github.com/turlamai/turlamai.github.io/blob/master/docs/PRODUCT-STANDARD.md),
   [documentation language policy](https://github.com/turlamai/turlamai.github.io/blob/master/docs/DOCUMENTATION-LANGUAGES.md)
   and [portfolio decisions](https://github.com/turlamai/turlamai.github.io/blob/master/PORTFOLIO.md)
   (follow the Chinese counterparts when preferred; both public user paths
   must express the same promises). Product plans and protocol owners stay
   in their owning repositories.
3. Record the repository starting SHA and the central-policy revision
   actually read in the PR or handoff. A link's presence is not proof that
   it was read; conversations and stale checkouts do not receive policy
   updates by themselves.

## Worktree hygiene

- Inspect the worktree and update the tracked branch from its remote with
  fast-forward-only semantics before editing.
- If the worktree is dirty, the branch has diverged or the remote cannot
  be reached, preserve the local state and report the condition. Do not
  stash, reset or edit an unverified base.
- Preserve other agents' dirty worktrees; use an isolated checkout when
  needed.
- Missing or offline policy inputs are reported as unverified, never
  claimed as current.

## Handoff as repository state

`docs/desktop-closeout-mobile-plan.md` is the agent-to-agent handoff for
the desktop and mobile milestones: read its **Next implementation
handoff**, implement only that bounded slice, update its evidence, run
the required tests and commit the coherent change so the next agent can
reproduce the context. Do not rely on prior chat history.

## Platform evidence

The local operating system decides only which acceptance legs can run
locally; it never reduces the required scope. Archive every platform
leg's `raco rivet acceptance --json` report and prove the union with
`raco rivet matrix <reports...> --json`; `raco rivet verify-remote`
dispatches the legs that are not local (issue #287). Capability classes
(guaranteed, conditional, platform-specific) are defined in
[product-acceptance.md](product-acceptance.md).
