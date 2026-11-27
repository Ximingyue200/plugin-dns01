#!/bin/sh
# Keep this fork in sync with its upstream, through the API GitHub's
# "Sync fork" button uses: POST /repos/{owner}/{repo}/merge-upstream.
#
#   GH_TOKEN=<token> ./scripts/sync-upstream.sh
#
# Exit codes: 0 already current or merged, 1 conflict or request failure.

set -eu

REPO=${REPO:-Ximingyue200/plugin-dns01}
BRANCH=${BRANCH:-main}
: "${GH_TOKEN:?a token with the repo scope is required}"

out=$(curl -s -m 60 -w '\n%{http_code}' -X POST \
    -H "Authorization: token $GH_TOKEN" \
    -H 'User-Agent: sync-upstream' \
    -H 'Accept: application/vnd.github+json' \
    -H 'Content-Type: application/json' \
    -d "{\"branch\":\"$BRANCH\"}" \
    "https://api.github.com/repos/$REPO/merge-upstream")

status=$(printf '%s' "$out" | tail -n 1)
body=$(printf '%s' "$out" | sed '$d')

case "$status" in
    200) echo "merged: $body" ;;
    204) echo 'already up to date' ;;
    409) echo "conflict: $body" >&2; exit 1 ;;
    *)   echo "failed (HTTP $status): $body" >&2; exit 1 ;;
esac
