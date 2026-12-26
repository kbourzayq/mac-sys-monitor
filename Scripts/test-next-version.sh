#!/bin/bash
# Checks next-version.sh in a temporary Git project.
set -euo pipefail
script="$(cd "$(dirname "$0")" && pwd)/next-version.sh"
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
cd "$t"
git init -q
save() { git add -A && git -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -qm "$1"; }
expect() { local got; got=$("$script"); [ "$got" = "$2" ] || { echo "FAILED: $1: \"$got\" instead of \"$2\""; exit 1; }; echo "ok: $1"; }

mkdir App; echo 1 >App/a; echo '    MARKETING_VERSION: "0.9"' >project.yml; save one
expect "the first release" 0.9.1
git tag v0.9.1
expect "the same code again" ""
echo 1 >README.md; save documents
expect "only documents changed" ""
echo 2 >App/a; save app
expect "the app changed" 0.9.2
git tag v0.9.2; git tag v0.9.10
echo 3 >App/a; save app
expect "10 comes after 9" 0.9.11
echo '    MARKETING_VERSION: "1.0"' >project.yml; save new
expect "a new first part starts again" 1.0.1
git tag v1.0.1
git checkout -q HEAD~1
expect "an old build run again" ""
echo '    MARKETING_VERSION: "1"' >project.yml
if "$script" 2>/dev/null; then echo "FAILED: a wrong version was accepted"; exit 1; fi
echo "ok: a wrong version is refused"
