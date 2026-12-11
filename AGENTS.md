# Agent rules

## Progress log: MEMORY.md

`MEMORY.md` in the repo root is a local progress log shared by every agent (Claude, Codex, Cursor, and others). It is git-ignored and must never be committed.

- Read it at the start of every session.
- If it is missing, create it with the heading `# Tel-Iseng progress log`.
- After each finished piece of work, append an entry at the bottom:

  ```
  ## YYYY-MM-DD - <agent> - <short title>
  - Done: what changed (files, endpoints, commits)
  - State: tests run and their result, pushed or not
  - Next: open items, decisions still waiting on the user
  ```

- Never write secrets, passwords, keys, tokens or MAGMA data into it.
