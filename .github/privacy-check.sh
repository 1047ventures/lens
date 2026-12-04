#!/usr/bin/env bash
# This repo is public. Fails if a change adds an email address or one of Emma's private names.
# Input on stdin: a unified diff. PR_TEXT (optional): the pull request's title and body.
# PRIVATE_TERMS (a GitHub secret, one name per line) is never printed, so the list stays private.
set -u
ADDED=$( { grep -E '^\+' | grep -vE '^\+\+\+' ; printf '%s\n' "${PR_TEXT:-}"; } || true )
FOUND=0

EMAILS=$(printf '%s\n' "$ADDED" | grep -oiE '[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}' \
  | grep -viE '@(example\.(com|org|net)|users\.noreply\.github\.com|anthropic\.com|x\.com)$' \
  | grep -viE '@[0-9]+x\.png$' | sort -u || true)
if [ -n "$EMAILS" ]; then
  echo "::error::This change adds email addresses, and the repo is public: $(echo $EMAILS | tr '\n' ' ')"
  FOUND=1
fi

if [ -n "${PRIVATE_TERMS:-}" ]; then
  HITS=0
  while IFS= read -r term; do
    term=$(printf '%s' "$term" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
    [ -z "$term" ] && continue
    if printf '%s\n' "$ADDED" | grep -qiwF -- "$term"; then HITS=$((HITS + 1)); fi
  done <<< "$PRIVATE_TERMS"
  if [ "$HITS" -gt 0 ]; then
    echo "::error::This change mentions $HITS private name(s) from the hidden list. Swap them for made-up examples."
    FOUND=1
  fi
fi

[ "$FOUND" -eq 0 ] && echo "Privacy check passed."
exit "$FOUND"
