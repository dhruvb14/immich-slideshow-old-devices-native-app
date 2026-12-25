#!/bin/bash
# .github/pictures.sh FOLDER    commits the pictures that changed to the pull request's branch,
# and shows them in a comment.  FOLDER is what .github/screens.sh left in build/changed.
# From the environment: BRANCH, TESTED (its commit), RESULT of the tests, PR, GH_TOKEN and
# what GitHub sets.
set -euo pipefail
[ "$(git rev-parse HEAD)" = "$TESTED" ]
rows=() n=0 raw=https://raw.githubusercontent.com/$GITHUB_REPOSITORY
for list in "$1"/*/changed.txt; do
	[ -f "$list" ] || continue
	from=$(dirname "$list"); device=$(basename "$from"); to=test/screenshots/$device
	[[ $device =~ ^(ios|android-[0-9]+)$ ]] || { echo "not a device: $device" >&2; exit 1; }
	mkdir -p "$to"
	while read -r f; do
		[[ $f =~ ^[a-z0-9-]+\.png$ ]] || { echo "not a picture: $f" >&2; exit 1; }
		was=new is=gone
		[ ! -f "$to/$f" ] || was="<img width=\"260\" src=\"$raw/$TESTED/$to/$f\">"
		if [ -f "$from/$f" ]; then cp "$from/$f" "$to/$f"; is="<img width=\"260\" src=\"$raw/COMMIT/$to/$f\">"
		else rm -f "${to:?}/$f"; fi
		rows+=("| ${f%.png}<br>$device | $was | $is |"); n=$((n + 1))
	done < "$list"
done
git add -A test/screenshots
if git diff --cached --quiet; then echo "no picture changed"; exit; fi
git -c user.name='github-actions[bot]' -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
	commit -qm "Pictures: $n changed in the tests of ${TESTED:0:7}"
new=$(git rev-parse HEAD)
git push -q origin "HEAD:refs/heads/$BRANCH"    # refused when somebody pushed meanwhile; that has tests of its own
# GitHub starts no tests for what a workflow pushes: the new commit says how they went
run=$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID
[ "$RESULT" = success ] && what="Passed" || what="FAILED"
gh api "repos/$GITHUB_REPOSITORY/statuses/$new" -f state="$RESULT" -f context=Tests -f target_url="$run" \
	-f description="$what on ${TESTED:0:7}; only pictures changed since" >/dev/null
{
	echo "### 🖼️ $n screenshots changed: please look at them before merging"
	echo
	echo "The tests made the same new pictures twice, so they are now in this pull request (${new:0:7}). A change that was not meant is a mistake to fix, not a picture to keep."
	[ "$RESULT" = success ] || printf '\n**Other tests failed:** [see the run](%s).\n' "$run"
	echo
	echo "| Screen | Before | Now |"; echo "|---|---|---|"
	for ((i = 0; i < n && i < 100; i++)); do echo "${rows[i]//COMMIT/$new}"; done
	[ $n -le 100 ] || printf '\nAnd %s more: see the commit.\n' $((n - 100))
} > "$RUNNER_TEMP/comment.md"
gh pr comment "$PR" -R "$GITHUB_REPOSITORY" --body-file "$RUNNER_TEMP/comment.md"
