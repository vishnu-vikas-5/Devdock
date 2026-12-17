#!/bin/sh
# devdock-pre-commit v1
#
# Installed by Devdock. Blocks a commit when it:
#   1. adds or changes a .env file (.env.example, .env.sample and
#      .env.template are allowed), or
#   2. adds a line that looks like a secret: AWS keys, private keys,
#      GitHub/Slack/Stripe/Google/OpenAI-style tokens, or an
#      api_key/secret/token/password assigned a long literal.
#
# It prints the file and line number of each finding, never the value.
# To allow one line on purpose, add the comment "devdock:allow" to it.
# To skip the check once (not recommended): git commit --no-verify

# If Devdock replaced an existing hook, run that one first.
hook_dir=$(dirname "$0")
if [ -x "$hook_dir/pre-commit.devdock-chained" ]; then
  "$hook_dir/pre-commit.devdock-chained" "$@" || exit $?
fi

found=0
report() {
  if [ "$found" -eq 0 ]; then
    echo "Devdock blocked this commit:" >&2
  fi
  found=1
  echo "  $1" >&2
}

# 1. Env files ----------------------------------------------------------
env_files=$(git diff --cached --name-only --diff-filter=ACMR \
  | grep -E '(^|/)\.env($|\.)' \
  | grep -vE '(^|/)\.env\.(example|sample|template|dist)$')
if [ -n "$env_files" ]; then
  echo "Devdock blocked this commit:" >&2
  found=1
  echo "$env_files" | while IFS= read -r f; do
    echo "  $f is an env file. Keep it out of git and add it to .gitignore." >&2
  done
fi

# 2. Secret-looking lines ------------------------------------------------
added=$(mktemp "${TMPDIR:-/tmp}/devdock-hook.XXXXXX") || exit 1
trap 'rm -f "$added"' EXIT INT TERM

# One line per added line: "<file>:<line><TAB><content>".
git diff --cached -U0 --no-color --no-ext-diff --diff-filter=ACMR \
  | awk '
      /^\+\+\+ / { f = substr($0, 7); next }
      /^@@/      { split($3, a, ","); n = substr(a[1], 2) + 0; next }
      /^\+/      { print f ":" n "\t" substr($0, 2); n++; next }
    ' \
  | grep -v 'devdock:allow' > "$added"

# check <label> <grep flags> <extended regex>
check() {
  label=$1; flags=$2; regex=$3
  # Match only the content after the tab, then keep only "<file>:<line>".
  hits=$(cut -f2- "$added" | grep -n $flags -e "$regex" | cut -d: -f1)
  [ -z "$hits" ] && return
  for i in $hits; do
    where=$(sed -n "${i}p" "$added" | cut -f1)
    report "$where looks like a secret ($label)."
  done
}

check "AWS access key ID"   -E  '(A3T[A-Z0-9]|AKIA|ASIA|ABIA|ACCA)[A-Z0-9]{16}'
check "AWS secret key"      -iE 'aws_?secret_?(access_?)?key["'"'"']?[[:space:]]*[:=][[:space:]]*["'"'"']?[A-Za-z0-9/+=]{40}'
check "private key"         -E  '-----BEGIN ([A-Z]+ )?PRIVATE KEY-----'
check "GitHub token"        -E  '(gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{60,})'
check "Slack token"         -E  'xox[abposr]-[A-Za-z0-9-]{10,}'
check "Stripe live key"     -E  '[rs]k_live_[A-Za-z0-9]{20,}'
check "Google API key"      -E  'AIza[0-9A-Za-z_-]{35}'
check "OpenAI/Anthropic-style key" -E 'sk-(proj-|ant-)?[A-Za-z0-9_-]{32,}'
check "hard-coded credential" -iE '(api[_-]?key|secret|token|passw(or)?d)["'"'"']?[[:space:]]*[:=][[:space:]]*["'"'"'][^"'"'"'[:space:]]{16,}["'"'"']'

if [ "$found" -ne 0 ]; then
  echo "" >&2
  echo "Move secrets into your .env (Devdock's Vault can manage it), or add" >&2
  echo "\"devdock:allow\" to a line that is safe. Skip once with --no-verify." >&2
  exit 1
fi
exit 0
