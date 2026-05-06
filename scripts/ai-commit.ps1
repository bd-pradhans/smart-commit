$ErrorActionPreference = "Stop"

# --- CONFIG ---
$MAX_DIFF_LINES = 200
$REDACT_PATTERN = '(api[_-]?key|token|secret|password|authorization)=?[A-Za-z0-9_\-]+'

# --- GET DIFF ---
$DIFF = git diff --cached

if ([string]::IsNullOrWhiteSpace($DIFF)) {
    Write-Host "ERROR: No staged files"
    exit 1
}

# --- REDACT SECRETS ---
$SAFE_DIFF = [regex]::Replace($DIFF, $REDACT_PATTERN, "[REDACTED]", "IgnoreCase")

# --- LIMIT SIZE ---
$SAFE_DIFF = ($SAFE_DIFF -split "`n") | Select-Object -First $MAX_DIFF_LINES
$SAFE_DIFF = $SAFE_DIFF -join "`n"

# --- CONSENT CHECK ---
if ($env:SMART_COMMIT_ENABLED -ne "true") {
    Write-Host "WARNING: Sending to Claude API is disabled by default for security."
    Write-Host "Enable with: `$env:SMART_COMMIT_ENABLED = 'true'"
    exit 1
}

Write-Host "Generating commit message..."

# --- PROMPT WITH CLEAR BOUNDARIES ---
$PROMPT = @"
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
$SAFE_DIFF
<<<END_GIT_DIFF>>>
"@

# --- CALL CLAUDE ---
$MSG = $PROMPT | claude

# --- VALIDATE & CLEAN OUTPUT ---
$MSG = $MSG -replace "`r", ""
$MSG = $MSG.Trim()

# Strip markdown code fencing if Claude wrapped the message
$MSG = $MSG -replace '```\w*\s*', ""
$MSG = $MSG -replace '\s*```', ""
$MSG = $MSG.Trim()

if ([string]::IsNullOrWhiteSpace($MSG)) {
    Write-Host "ERROR: Failed to generate commit message"
    exit 1
}

# Reject messages with suspicious shell metacharacters that could indicate injection
# Note: parentheses are allowed (used in conventional commits like feat(scope))
if ($MSG -match '[$`<>|;&]') {
    Write-Host "ERROR: Generated commit message contains suspicious characters"
    exit 1
}

Write-Host $MSG

# --- COMMIT WITH PROPER ESCAPING ---
# Use --% to stop parsing and -- to separate git options from message
& git commit -m $MSG

Write-Host "Committed"