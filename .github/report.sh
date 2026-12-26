#!/bin/bash
# .github/report.sh    keeps one issue open while the UI tests of main fail: opens it, brings its
# text up to date every night, and closes it when they pass.  From the environment: RESULT,
# GH_TOKEN and what GitHub sets.
set -euo pipefail
title="UI tests fail on main" repo=repos/$GITHUB_REPOSITORY
run=$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID
issue=$(gh api "$repo/issues?state=open&creator=github-actions%5Bbot%5D&per_page=100" -q "[.[] | select(.title == \"$title\" and .pull_request == null) | .number][0] // empty")
if [ "$RESULT" = success ]; then
	[ -n "$issue" ] || { echo "passed, and no issue is open"; exit; }
	gh issue comment "$issue" -R "$GITHUB_REPOSITORY" -b "They pass again on ${GITHUB_SHA:0:7}: [the run]($run)."
	gh issue close "$issue" -R "$GITHUB_REPOSITORY"; exit
fi
tmp=$(mktemp -d)
{
	echo "[The last run]($run), on ${GITHUB_SHA:0:7}. This text is brought up to date every night, and the issue closes when the tests pass."
	echo; echo "**What failed**"; echo
	gh api "$repo/actions/runs/$GITHUB_RUN_ID/jobs?per_page=100" -q '.jobs[] | select(.conclusion == "failure" or .conclusion == "cancelled" or .conclusion == "timed_out") | "- [\(.name)](\(.html_url))" + (if .conclusion == "failure" then "" else ": did not finish; it is cancelled too when GitHub has no Mac free" end)'
	for name in $(gh api "$repo/actions/runs/$GITHUB_RUN_ID/artifacts?per_page=100" -q '.artifacts[].name | select(startswith("pictures-"))'); do
		gh run download "$GITHUB_RUN_ID" -R "$GITHUB_REPOSITORY" -n "$name" -D "$tmp/$name" >&2
	done
	if [ -n "$(find "$tmp" -name changed.txt)" ]; then
		echo; echo "**Screens that changed**, the same way twice. Before and now are in the run's downloads, *screens-...*"; echo
		find "$tmp" -name changed.txt | sort | while read -r l; do echo "- $(basename "$(dirname "$l")"): $(sed 's/\.png$//' "$l" | paste -sd, - | sed 's/,/, /g')"; done
		echo; echo "Meant to? Start a branch, open a pull request and give it the label \`ui-tests\`: that adds the new pictures."
	fi
} > "$tmp/body.md"
cat "$tmp/body.md"
if [ -n "$issue" ]; then gh issue edit "$issue" -R "$GITHUB_REPOSITORY" --body-file "$tmp/body.md"
else gh issue create -R "$GITHUB_REPOSITORY" --title "$title" --body-file "$tmp/body.md"; fi
