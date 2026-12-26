#!/bin/bash
# Prints false when the last commit or merge changed only documents and the web page, and no release is waiting. Otherwise true.
set -euo pipefail

# A file moved into docs also counts at its old place.
files=$(git diff --no-renames --name-only HEAD^1 HEAD)
if [ -n "$files" ] && ! grep -qvE '^(docs/|[^/]*\.md$)' <<<"$files" && [ -z "$("$(dirname "$0")/next-version.sh")" ]; then
    echo false
else
    echo true
fi
