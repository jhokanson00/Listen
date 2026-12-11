#!/usr/bin/env bash
# Fails if a built Listen.app carries anything that looks like an API key or a private
# key, or if Listen's own code names a web address outside the short list below.
#
#   scripts/check-no-keys.sh path/to/Listen.app
#
# Why: people who install Listen bring their own AI. The rewrite runs on Apple's
# on-device model, or, only if they turn it on, on Claude with their own Anthropic API
# key, which Listen keeps in their keychain and sends only to api.anthropic.com. Listen
# ships no key, no proxy and no server of Jacob's. Run by build-app.sh on every build,
# so the release kit's build runs it too.
set -euo pipefail
export LC_ALL=C

APP="${1:?usage: check-no-keys.sh path/to/Listen.app}"
[ -d "$APP" ] || { echo "check-no-keys: $APP isn't there" >&2; exit 1; }

# Secrets, by their published shapes ("sk-" only at the start of a word, so "task-"
# isn't one). "sk-ant-" followed by key characters is an
# Anthropic key; the settings window's hint "(it starts with sk-ant-)" is not.
KEY_PATTERNS='(^|[^A-Za-z0-9_])sk-ant-[A-Za-z0-9_-]+|(^|[^A-Za-z0-9_])sk-(proj-)?[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{20,}|AIza[0-9A-Za-z_-]{35}|xox[abposr]-[A-Za-z0-9-]{10,}|(sk|rk)_live_[A-Za-z0-9]{16,}|-----BEGIN [A-Z ]*PRIVATE KEY-----'

# Web addresses Listen's own program may name: Anthropic's API (only when the user
# turns Claude on), where to get a key, Apple's plist DTD (in the embedded Info.plist)
# and Listen's own GitHub repo (the update feed). Sparkle's framework is checked for
# keys but not addresses: it is Sparkle's code, pinned to an exact version.
ALLOWED_HOSTS='api.anthropic.com console.anthropic.com docs.anthropic.com docs.claude.com platform.claude.com www.apple.com github.com'

problems=0

while IFS= read -r -d '' f; do
  hits="$(grep -a -o -E "$KEY_PATTERNS" "$f" | sort -u || true)"
  if [ -n "$hits" ]; then
    # Never print a key in full, even a found one.
    printf '%s\n' "$hits" | while IFS= read -r h; do
      echo "  FAIL  ${f#"$APP"/} contains what looks like a key: ${h:0:10}…"
    done
    problems=$((problems + 1))
  fi
done < <(find "$APP" -type f -print0)

MAIN="$APP/Contents/MacOS/Listen"
if [ -f "$MAIN" ]; then
  # Read the program without its code signature: a Developer ID signature carries
  # Apple's certificates, which name Apple's own certificate servers (crl.apple.com,
  # ocsp.apple.com). Those aren't Listen's; addresses in Listen's code still count.
  unsigned="$(mktemp)"
  trap 'rm -f "$unsigned"' EXIT
  cp "$MAIN" "$unsigned"
  codesign --remove-signature "$unsigned" 2>/dev/null || true
  hosts="$(grep -a -o -E 'https?://[A-Za-z0-9.-]+' "$unsigned" | sed -E 's#^https?://##' | sort -u || true)"
  while IFS= read -r host; do
    [ -n "$host" ] || continue
    ok=0
    for a in $ALLOWED_HOSTS; do [ "$host" = "$a" ] && ok=1; done
    if [ "$ok" = 0 ]; then
      echo "  FAIL  Listen's program names a web address outside the allowed list: $host"
      problems=$((problems + 1))
    fi
  done <<<"$hosts"
else
  echo "  FAIL  no main program at Contents/MacOS/Listen"
  problems=$((problems + 1))
fi

if [ "$problems" -gt 0 ]; then
  echo "check-no-keys: $(basename "$APP") FAILS ($problems problem(s)). Listen must ship no API key." >&2
  exit 1
fi
echo "check-no-keys: no API keys or private keys in $(basename "$APP"); web addresses only: ${hosts//$'\n'/ }"
