#!/bin/bash
# What release.yml does on GitHub's Releases page and with the file VERSION:
#   plan      after somebody published a release: build it, or, if VERSION on main is
#             older, ask for the new one in a pull request and make the release a draft;
#             after VERSION changed on main: build that version
#   publish FILE...    adds the files, and publishes the release at this commit
# Needs GH_TOKEN, GH_REPO, GITHUB_SHA, and TAG if there is a release.
# test/release.sh tries it with an invented GitHub.
set -euo pipefail
R=repos/$GH_REPO
die() { echo "::error::$*"; exit 1; }
tagged() { gh api "$R/git/matching-refs/tags/$1" -q ".[] | select(.ref == \"refs/tags/$1\") | .object.sha"; }
code() { local a b c; IFS=. read -r a b c <<< "$1"; echo $((a * 10000 + b * 100 + c)); }       # as in android/build.sh
valid() { [[ $1 =~ ^(0|[1-9][0-9]?)\.(0|[1-9][0-9]?)\.(0|[1-9][0-9]?)$ ]]; }
look() {        # is there a release $TAG, a draft or not, with how many files?
	local s; s=$(gh release view "$TAG" --json isDraft,assets,isPrerelease,body -q '"\(.isDraft) \(.assets | length) \(.isPrerelease) \(.body | length)"' 2>&1) ||
		case $s in *'release not found'*) s= ;; *) die "$s" ;; esac
	read -r draft files pre text <<< "${s:-none 0 false 0}"
}
hold() {        # a draft until it has its files, and its tag is made then, at the right commit
	gh release edit "$TAG" --draft
	[ -z "$(tagged "$TAG")" ] || gh api -X DELETE "$R/git/refs/tags/$TAG"
}
ask() {         # a pull request that changes VERSION to $1
	local b=release/v$1 main old url
	url=$(gh pr list --head "$b" --base main --state open --json url -q '.[].url')
	if [ -z "$url" ]; then
		main=$(gh api "$R/git/ref/heads/main" -q .object.sha)
		if [ -n "$(gh api "$R/git/matching-refs/heads/$b" -q ".[] | select(.ref == \"refs/heads/$b\") | .ref")" ]; then
			gh api -X PATCH "$R/git/refs/heads/$b" -f sha="$main" -F force=true > /dev/null
		else gh api "$R/git/refs" -f ref="refs/heads/$b" -f sha="$main" > /dev/null; fi
		old=$(gh api "$R/contents/VERSION?ref=$b" -q .sha)
		gh api -X PUT "$R/contents/VERSION" -f message="Version $1" -f branch="$b" -f sha="$old" -f content="$(echo "$1" | base64)" > /dev/null
		url=$(gh pr create --base main --head "$b" --title "Version $1" --body "Merge this to release $1. Wait for the checks first: nothing is tested after that. GitHub then builds both apps, and publishes the release with their files and the text you wrote. Until then it is a draft on the Releases page.

No release after all? Close this, and delete the draft.") ||
			die "the branch $b is ready, but GitHub did not let this open the pull request. Allow it under Settings, Actions, General: Allow GitHub Actions to create and approve pull requests. Then re-run this."
	fi
	echo "Merge $url to release $1." | tee -a "$GITHUB_STEP_SUMMARY"
}

case $1 in
plan)
	V=$(cat VERSION)
	if [ "$GITHUB_EVENT_NAME" = release ]; then
		new=${TAG#v}
		[ "$TAG" = "v$new" ] && valid "$new" || die "the tag $TAG has to be v and the version, such as v1.2.3, with each part below 100"
		if [ "$new" != "$V" ]; then
			now=$(gh api "$R/contents/VERSION?ref=main" -H "Accept: application/vnd.github.raw+json")
			[ "$new" != "$now" ] || die "main has version $new already, but the tag is on an older commit. Delete the release and its tag, and publish it again with the target main"
			[ "$(code "$new")" -gt "$(code "$now")" ] || die "$new is not newer than $now, the version on main"
			ask "$new"
			hold
			exit 0
		fi
	else
		valid "$V" || die "VERSION has to be such as 1.2.3, with each part below 100"
		TAG=v$V; look
		if [ "$draft" = false ] && [ "$files" -gt 0 ] && [ "$(tagged "$TAG")" != "$GITHUB_SHA" ]; then die "$TAG is released already"; fi
	fi
	echo "tag=$TAG" >> "$GITHUB_OUTPUT" ;;
publish)
	shift; look
	if [ "$draft" = none ]; then gh release create "$TAG" --draft --target "$GITHUB_SHA" --title "Photo Frame ${TAG#v}" --notes ""; draft=true; fi
	old=$(tagged "$TAG")
	if [ -n "$old" ] && [ "$old" != "$GITHUB_SHA" ]; then
		[ "$draft" = true ] || [ "$files" = 0 ] || die "$TAG is released already, from another commit"
		hold; draft=true
	fi
	gh release upload "$TAG" "$@" --clobber
	if [ "$text" = 0 ]; then
		gh api "$R/releases/generate-notes" -f tag_name="$TAG" -f target_commitish="$GITHUB_SHA" -q .body > notes.md
		gh release edit "$TAG" --notes-file notes.md
	fi
	if [ "$draft" = true ]; then
		latest=(--latest); [ "$pre" = false ] || latest=()
		gh release edit "$TAG" --draft=false --target "$GITHUB_SHA" ${latest[@]+"${latest[@]}"}
	fi ;;
*) die "plan or publish?" ;;
esac
