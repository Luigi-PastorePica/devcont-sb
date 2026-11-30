#!/usr/bin/env bash
# git-commit-identity.sh — deterministic git commit attribution for agents.
#
# Mode is read from the persisted mode file ($HOME/.git-commit-identity),
# which setup-container.sh writes at container start and which the agent can
# update when the user explicitly asks to switch. This is what makes the
# choice deterministic: the agent never guesses — it reads the mode file and
# applies it mechanically.
#
# Usage:
#   git-commit-identity.sh [mode] <commit-message>   # mode: "user" (default) or "agent"
#   git-commit-identity.sh user "feat: add thing"     # one-off: user as author for this commit
#   git-commit-identity.sh agent "fix: bug"           # one-off: agent as author for this commit
#   git-commit-identity.sh                            # use persisted mode, prompt for message
#
# One-off mode argument applies to THIS commit only and does NOT change the
# persisted mode file. Use `git-commit-identity.sh --set-mode user|agent` to
# change the default for all future commits.

set -euo pipefail

IDENTITY_FILE="$HOME/.git-commit-identity"

# Resolve identity without hardcoding specific names or emails.
# Precedence: env var (from Dockerfile/devcontainer.json) > persisted file
#             > git config > system user > generic placeholder.
# Env vars are set by setup-container.sh from containerEnv/Dockerfile ENV and can
# be overridden at container creation time without touching these scripts.
#
# Note: setup-container.sh exports GIT_CONFIG_GLOBAL="" and GIT_CONFIG_NOSYSTEM=1
# for credential isolation, so we temporarily unset those when reading git config
# so the lookup isn't silently blocked. (The host's ~/.gitconfig is not mounted
# inside the container, so this read often finds nothing — env vars are the
# reliable source of the user's identity.)
if [ -z "${GIT_COMMIT_AUTHOR_NAME:-}" ]; then
  GIT_COMMIT_AUTHOR_NAME="$(env -u GIT_CONFIG_GLOBAL -u GIT_CONFIG_NOSYSTEM -u GIT_CONFIG_SYSTEM git config --get user.name 2>/dev/null || whoami 2>/dev/null || echo 'user')"
  export GIT_COMMIT_AUTHOR_NAME
fi
if [ -z "${GIT_COMMIT_AUTHOR_EMAIL:-}" ]; then
  GIT_COMMIT_AUTHOR_EMAIL="$(env -u GIT_CONFIG_GLOBAL -u GIT_CONFIG_NOSYSTEM -u GIT_CONFIG_SYSTEM git config --get user.email 2>/dev/null || echo "${GIT_COMMIT_AUTHOR_NAME}@localhost")"
  export GIT_COMMIT_AUTHOR_EMAIL
fi

# Agent identity is intentionally generic (not tied to Claude Code specifically —
# Codex, OpenRouter, or any other agent may run in this container).
: "${GIT_COMMIT_AGENT_NAME:=Agent}"
: "${GIT_COMMIT_AGENT_EMAIL:=agent@localhost}"
: "${GIT_COMMIT_MODE:=user}"
export GIT_COMMIT_AGENT_NAME GIT_COMMIT_AGENT_EMAIL GIT_COMMIT_MODE

# Load persisted identity if present
if [ -f "$IDENTITY_FILE" ]; then
  # shellcheck disable=SC1090
  . "$IDENTITY_FILE"
fi

# --- argument parsing -----------------------------------------------------
ONE_OFF_MODE=""
COMMIT_MSG=""

if [ "$#" -ge 1 ] && [ "$1" = "--set-mode" ]; then
  if [ "$#" -lt 2 ]; then
    echo "Usage: $0 --set-mode user|agent" >&2
    exit 2
  fi
  NEW_MODE="$2"
  if [ "$NEW_MODE" != "user" ] && [ "$NEW_MODE" != "agent" ]; then
    echo "Error: mode must be 'user' or 'agent', got '$NEW_MODE'" >&2
    exit 2
  fi
  cat > "$IDENTITY_FILE" <<IDENTITY_EOF
GIT_COMMIT_AUTHOR_NAME=$GIT_COMMIT_AUTHOR_NAME
GIT_COMMIT_AUTHOR_EMAIL=$GIT_COMMIT_AUTHOR_EMAIL
GIT_COMMIT_AGENT_NAME=$GIT_COMMIT_AGENT_NAME
GIT_COMMIT_AGENT_EMAIL=$GIT_COMMIT_AGENT_EMAIL
GIT_COMMIT_MODE=$NEW_MODE
IDENTITY_EOF
  chmod 600 "$IDENTITY_FILE"
  # Update in-memory too
  GIT_COMMIT_MODE="$NEW_MODE"
  echo "Commit identity mode set to: $NEW_MODE"
  exit 0
fi

if [ "$#" -ge 1 ] && [ "$1" = "user" ] || [ "$1" = "agent" ]; then
  ONE_OFF_MODE="$1"
  shift
fi

if [ "$#" -gt 0 ]; then
  COMMIT_MSG="$*"
fi

# --- resolve effective mode -----------------------------------------------
EFFECTIVE_MODE="${ONE_OFF_MODE:-$GIT_COMMIT_MODE}"

# --- build the commit command ---------------------------------------------
# Base: always commit with GIT_AUTHOR_* set explicitly so nothing is left to
# the container's default (dev@hostname) or the system git config.
export GIT_AUTHOR_NAME="$GIT_COMMIT_AUTHOR_NAME"
export GIT_AUTHOR_EMAIL="$GIT_COMMIT_AUTHOR_EMAIL"
export GIT_COMMITTER_NAME="$GIT_COMMIT_AUTHOR_NAME"
export GIT_COMMITTER_EMAIL="$GIT_COMMIT_AUTHOR_EMAIL"

if [ "$EFFECTIVE_MODE" = "agent" ]; then
  # Agent is the author. Committer == author (no user trailer).
  export GIT_AUTHOR_NAME="$GIT_COMMIT_AGENT_NAME"
  export GIT_AUTHOR_EMAIL="$GIT_COMMIT_AGENT_EMAIL"
  export GIT_COMMITTER_NAME="$GIT_COMMIT_AGENT_NAME"
  export GIT_COMMITTER_EMAIL="$GIT_COMMIT_AGENT_EMAIL"
  AGENT_TRAILER=""
else
  # User is the author; agent is credited via Co-Authored-By trailer.
  export GIT_AUTHOR_NAME="$GIT_COMMIT_AUTHOR_NAME"
  export GIT_AUTHOR_EMAIL="$GIT_COMMIT_AUTHOR_EMAIL"
  export GIT_COMMITTER_NAME="$GIT_COMMIT_AUTHOR_NAME"
  export GIT_COMMITTER_EMAIL="$GIT_COMMIT_AUTHOR_EMAIL"
  AGENT_TRAILER="Co-Authored-By: $GIT_COMMIT_AGENT_NAME <$GIT_COMMIT_AGENT_EMAIL>"
fi

# --- prompt for message if none given -------------------------------------
if [ -z "$COMMIT_MSG" ]; then
  if [ -t 0 ]; then
    read -r -p "Commit message: " COMMIT_MSG
  else
    echo "Error: no commit message provided and stdin is not a TTY" >&2
    exit 2
  fi
fi

# --- execute the commit ---------------------------------------------------
if [ -n "$AGENT_TRAILER" ]; then
  git commit -m "$COMMIT_MSG" -m "$AGENT_TRAILER"
else
  git commit -m "$COMMIT_MSG"
fi
