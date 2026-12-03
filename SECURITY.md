# Design, Architecture & Security Decisions

This document records the design principles, architecture decisions, and security tradeoffs for the devcont-sb devcontainer. It is the single source of truth referenced by the READMEs.

## Objectives

1. **No sensitive information reachable by the coding agent** — private keys, tokens, and credentials must not be exfiltratable or abusable by code the agent runs.
2. **No unintended changes to files on the host** — the container must not write to the host repo tree or mutate host-side configuration/state.

These are guidance for regular agentic coding sessions, not a guarantee against container-runtime escapes (see "Out of Scope").

---

## Design Principles

- **Least privilege:** run as non-root `dev` user; no passwordless sudo; no Docker socket.
- **Read-only host mounts:** host `~/.claude` is mounted read-only as `~/.claude-host`; the host repo is mounted read-only at `/workspaces/host-repo`.
- **No router keys in the container:** the `.claude-code-router` directory (sqlite, logs, raw traces) is never mounted into the container. Only a single read-only WIF token file is bind-mounted for Claude Code → CCR authentication.
- **Network-only CCR access:** the container reaches the host CCR at `host.docker.internal:3456` over TCP. No local router binary or middleware runs inside the container.
- **Container-internal secrets:** `.env.local` (containing `GH_TOKEN`) and `~/.gh-token.tmp` are written to container-internal paths only — never to the host-mounted repo at `/workspaces/host-repo`.

---

## Architecture Decisions

| Decision | Rationale |
|----------|-----------|
| CCR reached via `host.docker.internal:3456` | Centralized logging, routing, and auth stay on the host; container has zero filesystem access to router keys/logs. |
| Host `~/.claude` mounted read-only at `~/.claude-host`, then copied into container | Host settings.json is never modified by the container. Container-specific values are merged on top of the copy. |
| Workspace copied from `/workspaces/host-repo` → `/home/dev/devcont-sb` at startup | The host repo mount is read-only; the working copy is container-internal so setup scripts can write `.env.local` without touching host files. |
| Git credential helper uses `GH_TOKEN` env var only | Isolates git from host credentials (`GIT_CONFIG_NOSYSTEM=1`, `SSH_AUTH_SOCK` unset, credential helpers cleared). |
| Short-lived GitHub App installation tokens via host endpoint | Tokens are repo-scoped to `ALLOWED_GH_REPOS`, valid ~1 hr, cannot call `/user` (no user-to-server OAuth). |

---

## Security Decisions

### CCR_REMOTE_SYNC disabled (F2)
`CCR_REMOTE_SYNC_ENABLED=0` by default in `setup-container.sh`. This removes the container → host CCR mutation channel (`host.docker.internal:3456/__ccr/remote`) that could otherwise modify host-side CCR state (sqlite, profile config). Re-enable only if a specific sync requirement is identified.

### No passwordless sudo (F3)
`/etc/sudoers.d/dev` contains `dev ALL=(ALL) NOPASSWD: NONE`. No command can be run as root without a password. This closes a privilege-escalation / host-change vector and aligns with the README's "no passwordless sudo" claim.

### Token audit log not tracked (F4)
`host-token-endpoint/gh_token_audit.log` is gitignored and was never committed. It remains a local host-side artifact; logging is still enabled in `token_endpoint.py` (tokens masked to first 8 chars only).

### `.env.local` written to container copy only (F1)
`.env.local` is written to `/home/dev/devcont-sb/.env.local` and `/home/dev/.env.local`, both container-internal. Nothing writes to `/workspaces/host-repo` (read-only host mount).

---

## Accepted Compromises (documented tradeoffs)

These are deliberate risks accepted after deliberation. Revisit if you identify alternatives.

1. **Plaintext `GH_TOKEN` in agent-reachable files** — `.env.local` and `~/.gh-token.tmp` contain the full installation token in plaintext. No alternative was identified for giving the agent scoped, time-limited (~1 hr) pull/push access to the remote repo. Mitigation: token is repo-scoped to `ALLOWED_GH_REPOS`, short-lived, and the host endpoint can be killed to revoke.

2. **CCR WIF token bind-mounted into the container** — `${localEnv:HOME}/.claude-code-router/bin/ccr-claude-code-wif-token-default-claude-code` is mounted read-only and copied to `~/.claude/bin/`. This is how Claude Code authenticates to the host CCR. It is narrower than the previous approach of mounting the entire `.claude-code-router` directory. An ephemeral on-demand token mechanism would be preferable if one can be identified.

---

## Out of Scope

- Container-runtime escape vulnerabilities (noted in the README as a known limitation; the objective is protection during regular agentic coding sessions, not runtime hardening).
- The host-side `token_endpoint.py` itself (PEM handling, JWT signing) — audited separately if needed; it runs on the host and is not agent-reachable directly.
- OpenRouter / CCR inference provider keys — managed by the host router, not mounted into the container.

---

## Verification Checklist

After any change to the devcontainer setup, confirm:

- [ ] `.env.local` contains no `GH_TOKEN=` in the host repo (`/workspaces/host-repo`)
- [ ] `CCR_REMOTE_SYNC_ENABLED=0` in the running container
- [ ] `sudo -l` for dev returns no passwordless commands
- [ ] `git ls-files host-token-endpoint/gh_token_audit.log` returns nothing (not tracked)
- [ ] Host `~/.claude` is still mounted read-only; no `.claude-code-router` mount; no Docker socket
- [ ] Agent can still `git clone/fetch/push` via the credential helper within `ALLOWED_GH_REPOS`
- [ ] Agent can still reach and authenticate to the CCR at `host.docker.internal:3456`
