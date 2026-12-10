#!/bin/sh
# Stamps the git branch, short SHA, and build date into the built app's Info.plist, so a
# Debug build can say which checkout it came from (#130). Runs as an Xcode build phase
# (project.yml) after Info.plist processing, on the built copy, never on Annotate/Info.plist.
#
# Every other configuration, Release included, is left alone so its Info.plist stays exactly
# as before. Fails soft: without git, or outside a repository, it removes any stale keys and
# the app shows "Dev build" without the details. Never fails the build.

plist="${TARGET_BUILD_DIR}/${INFOPLIST_PATH}"
buddy=/usr/libexec/PlistBuddy

# Only Debug, matching the #if DEBUG that reads these keys (BuildIdentity.current).
if [ "${CONFIGURATION}" != "Debug" ]; then
	exit 0
fi
if [ ! -f "$plist" ]; then
	echo "warning: stamp_build_info: no Info.plist at $plist"
	exit 0
fi

# Incremental builds reuse the stamped plist, so clear the old values before writing.
for key in AnnotateGitBranch AnnotateGitCommit AnnotateBuildDate; do
	"$buddy" -c "Delete :$key" "$plist" >/dev/null 2>&1
done

set_key() {
	"$buddy" -c "Add :$1 string $2" "$plist" >/dev/null 2>&1 ||
		echo "warning: stamp_build_info: could not write $1"
}

set_key AnnotateBuildDate "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

if ! command -v git >/dev/null 2>&1; then
	echo "warning: stamp_build_info: git not found, skipping branch and commit"
	exit 0
fi

commit=$(git -C "${SRCROOT}" rev-parse --short HEAD 2>/dev/null)
if [ -z "$commit" ]; then
	echo "warning: stamp_build_info: ${SRCROOT} is not a git checkout, skipping branch and commit"
	exit 0
fi
set_key AnnotateGitCommit "$commit"

# A detached HEAD (CI checkouts, a checked-out tag or PR head) has no branch name.
branch=$(git -C "${SRCROOT}" rev-parse --abbrev-ref HEAD 2>/dev/null)
if [ -n "$branch" ] && [ "$branch" != "HEAD" ]; then
	set_key AnnotateGitBranch "$branch"
fi

exit 0
