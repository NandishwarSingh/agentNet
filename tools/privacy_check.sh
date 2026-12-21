#!/bin/sh
# Fails if any file tracked in the given git repository (default: this one)
# holds something that must never be public: a home directory path, an email
# address, a token or private key, or a sandbox's login files.
set -u
repo="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "$repo" || exit 2
fail=0

# Login and config folders that live in worker sandboxes, never in git.
bad_paths=$(git ls-files | grep -E '(^|/)(\.commandcode|\.claude|\.config|\.ssh|\.gnupg|\.aws)/|(^|/)(auth|credentials|token)s?\.json$|\.pem$|(^|/)id_(rsa|ed25519)' || true)
if [ -n "$bad_paths" ]; then
    echo "privacy: login or key files are tracked:"
    echo "$bad_paths" | sed 's/^/  /'
    fail=1
fi

check() {
    what="$1"; pattern="$2"
    hits=$(git ls-files -z | xargs -0 grep -I -n -E "$pattern" -- 2>/dev/null | grep -v -E '^LICENSE:' || true)
    if [ -n "$hits" ]; then
        echo "privacy: $what:"
        echo "$hits" | cut -c1-120 | sed 's/^/  /'
        fail=1
    fi
}
check "home directory path" '/(Users|home)/[A-Za-z0-9._-]+'
check "email address" '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+\.[A-Za-z0-9.-]*[A-Za-z]{2,}'
check "token or key" '(gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|sk-[A-Za-z0-9_-]{20,}|xox[abprs]-[A-Za-z0-9-]{10,}|AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY-----)'

[ "$fail" -eq 0 ] && echo "privacy: clean ($(git ls-files | wc -l | tr -d ' ') tracked files)"
exit "$fail"
