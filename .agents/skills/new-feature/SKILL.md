---
name: new-feature
description: Start a new task in an isolated Git worktree branched from the repo's current default branch so multiple agents can work on the same repo in parallel without conflicts. Use at the beginning of every new feature, fix, or task — before writing any code.
---

# New Feature

Every task gets its own worktree and branch, created from the latest remote
default branch (`origin/HEAD`). Never build on the default branch, and never
reuse another agent's worktree or branch.

## Harness deltas — read first

- **Harness-managed checkouts**: if Claude Code, Cursor, or another platform
  already opened the task in a managed worktree with an assigned branch (for
  example `.claude/worktrees/<name>`, branches named `worktree-*`, or Cursor
  Cloud branches such as `seankrux/<task>-<suffix>`), keep that branch and
  checkout. Skip steps 3–4 and apply steps 1, 2, and 5 there; do not create a
  second worktree or branch.
- If the harness opened an ordinary repo checkout on the default branch, it is
  **not** an isolated task checkout. Follow all steps and create the worktree
  yourself.
- Any other harness: follow all steps.

## Steps

1. **Sync and identify the default branch**:

   ```bash
   git fetch --prune origin
   git remote set-head origin --auto
   ```

   `origin/HEAD` should now name the remote default branch (for example
   `origin/main` or `origin/master`). Use `origin/HEAD` rather than assuming
   `main`; some repos use `master` or another integration branch.

2. **Scope check**: run `gh pr list` and skim the open PRs' changed files
   (`gh pr diff <n> --name-only`). If your task needs files another open PR
   is editing, **stop and ask for direction** instead of proceeding. Also
   check for uncommitted work in the checkout — another agent may be
   mid-task.

3. **Name the task**: lowercase-with-hyphens plus a short unique suffix,
   e.g. `user-auth-0816a`. If `git worktree add` fails because the name
   exists, pick a different name — never force or reuse.

4. **Create the worktree** outside the parent checkout when possible:

   ```bash
   repo_root=$(git rev-parse --show-toplevel)
   worktrees_root="$(dirname "$repo_root")/$(basename "$repo_root")-worktrees"
   mkdir -p "$worktrees_root"
   git worktree add --no-track "$worktrees_root/<task-name>" \
     -b <branch-prefix>/<task-name> origin/HEAD
   ```

   A sibling worktree directory cannot appear as an untracked gitlink in the
   parent checkout. If you use a directory inside the repo instead, first
   verify it is ignored with `git check-ignore -v <worktrees-dir>`; do not use
   an unignored directory. Use a consistent branch prefix (e.g. `agent/`), or
   follow the repo's conventions if it defines them.

5. **Enter and verify**: skip `cd` if your harness already opened the
   assigned worktree. Otherwise, enter the worktree using the path from step 4
   or the path supplied by the harness. Then verify the branch and freshness:

   ```bash
   git branch --show-current   # must print the task branch, not the default branch
   git merge-base --is-ancestor origin/HEAD HEAD
   ```

   The `merge-base` check confirms the checkout includes the latest remote
   default-branch commit. If it fails, stop and update or recreate the task
   branch before writing code. If you are working in a fork, sync its default
   branch from the upstream repository first.

   Initialize submodules, then install dependencies fresh in that checkout
   (worktrees share neither dependency directories nor submodule working
   trees):

   ```bash
   git submodule update --init --recursive
   ```

   Confirm the runtime version the repo requires before running anything; use
   the repo's documented install and verification commands.

## Remember

- Worktrees do **not** isolate shared resources: dev-server ports, shared
  databases, and dependency lockfiles are global. Confirm a port answers
  *your* process (`lsof -i :<port>`) before trusting what it serves, and
  resolve lockfile conflicts by regenerating, never by hand-merging.
- Worktree removal deletes ignored files as well as tracked files. Before
  cleanup, copy out any generated data, credentials, build outputs, or other
  ignored artifacts that must survive; do not assume a clean `git status`
  means nothing valuable will be deleted.
- Keep the worktree until the PR is merged or closed. Before cleanup, confirm
  the PR outcome. If it was closed without merging, preserve any commits you
  still need before deleting anything. If the remote task branch still exists,
  verify the local task branch has no unpublished commits:

  ```bash
  git fetch --prune origin
  git merge-base --is-ancestor <branch-prefix>/<task-name> \
    origin/<branch-prefix>/<task-name>
  ```

  If that check fails, stop and preserve or push the missing commits before
  deleting anything. If the remote branch was deleted after a merge, that is
  expected and safe; do not treat it as unpublished work. Only then clean up:

  ```bash
  cd <repo-root>
  git worktree remove <worktrees-dir>/<task-name>
  git branch -D <branch-prefix>/<task-name>
  ```

  `-D` is expected after the safety check: after a squash- or rebase-merge,
  `-d` refuses even though the pushed work is merged.
