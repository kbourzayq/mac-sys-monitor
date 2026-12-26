#!/bin/bash
# Prints the version to release, such as 0.9.4, or nothing when the app hasn't changed since the last release.
# The first two numbers come from MARKETING_VERSION in project.yml; the last one counts up from the tags.
set -euo pipefail

base=$(sed -n 's/^ *MARKETING_VERSION: "\(.*\)"$/\1/p' project.yml)
[[ "$base" =~ ^[0-9]+\.[0-9]+$ ]] || { echo "MARKETING_VERSION in project.yml must be two numbers, such as 0.9" >&2; exit 1; }

last=$(git tag --list 'v*' --sort=-v:refname | sed -n 1p)
if [ -n "$last" ]; then
    # Running an old build again must not publish old code as the newest version.
    git merge-base --is-ancestor "$last" HEAD || exit 0
    # What ends up in the app. Documents and tests don't make a release.
    if git diff --quiet "$last" HEAD -- App Core Helper project.yml Scripts/package.sh; then exit 0; fi
fi
number=$(git tag --list "v$base.*" | sed "s/^v$base\.//" | sort -n | sed -n '$p')
echo "$base.$((${number:-0} + 1))"
