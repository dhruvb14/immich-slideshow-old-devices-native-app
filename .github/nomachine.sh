#!/bin/bash
# .github/nomachine.sh RUN    succeeds when the run failed only because GitHub had no machine
# for a job: nothing was tested, so it is worth another try.  A test that failed, a job that
# took too long or one cancelled by hand does not count.  From the environment: GH_TOKEN and
# what GitHub sets.
set -euo pipefail
repo=repos/$GITHUB_REPOSITORY found=
jobs=$(gh api "$repo/actions/runs/$1/jobs?per_page=100" -q '.jobs[] | select((.conclusion == "failure" or .conclusion == "cancelled") and .name != "report" and .name != "pictures") | .id')
for job in $jobs; do
	gh api "$repo/check-runs/$job/annotations" -q '.[].message' | grep -q 'was not acquired by Runner' || exit 1
	found=yes
done
[ -n "$found" ]
