#!/bin/bash
# .github/passed.sh    prints the address of an earlier run in which the UI tests of main passed
# on this very commit, such as the one a release is tagged on; nothing when there is none.
# Only runs at night or by hand count: those test everything.  From the environment: GH_TOKEN
# and what GitHub sets.
set -euo pipefail
gh api "repos/$GITHUB_REPOSITORY/actions/workflows/ui.yml/runs?head_sha=$GITHUB_SHA&branch=main&status=success&per_page=100" \
	-q '[.workflow_runs[] | select(.event == "schedule" or .event == "workflow_dispatch") | .html_url][0] // empty'
