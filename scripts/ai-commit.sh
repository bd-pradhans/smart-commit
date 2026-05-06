#!/bin/bash

set -e

# --- CONFIG ---
MAX_DIFF_LINES=200
REDACT_PATTERNS="api[_-]?key|token|secret|password|authorization"

# --- GET DIFF ---
DIFF=$(git diff --cached)

if [ -z "$DIFF" ]; then
  echo "ERROR: No staged files"
  exit 1
fi

# --- REDACT SECRETS ---
SAFE_DIFF=$(echo "$DIFF" | sed -E "s/($REDACT_PATTERNS)=?[A-Za-z0-9_\-]+/[REDACTED]/gi")

# --- LIMIT SIZE ---
SAFE_DIFF=$(echo "$SAFE_DIFF" | head -n $MAX_DIFF_LINES)

# --- CONSENT CHECK ---
if [ "$SMART_COMMIT_ENABLED" != "true" ]; then
  echo "WARNING: Sending to Claude API is disabled by default for security."
  echo "Enable with: export SMART_COMMIT_ENABLED=true"
  exit 1
fi

echo "Generating commit message..."

PROMPT=$(cat <<'EOF'
Generate a commit message based on the following git diff.

Determine:
- What changed (feature, fix, refactor, chore, etc.)
- Scope (auth, api, ui, db, etc.)
- Impact (bug fix, performance, cleanup)

Format:
<type>(<scope>): <short summary>

Rules:
- Summary ≤ 72 characters
- No trailing period
- Be specific
- Use lowercase type
- Output ONLY the commit message
- No explanation

<<<START_GIT_DIFF>>>
EOF
)

PROMPT="$PROMPT"$'\n'"$SAFE_DIFF"$'\n'"<<<END_GIT_DIFF>>>"

MSG=$(echo "$PROMPT" | claude)

# --- VALIDATE & CLEAN OUTPUT ---
MSG=$(echo "$MSG" | tr -d '\r')
# Strip markdown code fencing if Claude wrapped the message
MSG=$(echo "$MSG" | sed 's/^```[a-zA-Z0-9]*[[:space:]]*//; s/[[:space:]]*```$//')
MSG=$(echo "$MSG" | sed -e 's/^[[:space:]]*//; s/[[:space:]]*$//')

if [ -z "$MSG" ]; then
  echo "ERROR: Failed to generate commit message"
  exit 1
fi

# Reject messages with suspicious shell metacharacters that could indicate injection
# Note: parentheses are allowed (used in conventional commits like feat(scope))
if echo "$MSG" | grep -qE '[$`<>|;&]'; then
  echo "ERROR: Generated commit message contains suspicious characters"
  exit 1
fi

echo "$MSG"

# Use array syntax to properly escape the message (prevents command injection)
git commit -m "$MSG"

echo "Committed"