#!/bin/bash

# Copyright (c) Arduino s.r.l. and/or its affiliated companies
# SPDX-License-Identifier: Apache-2.0

# Report which tools in tools/ have changes committed after their latest
# release tag (tools/<name>/X.Y.Z) and therefore need a new tag.
#
# A tool is affected by changes to its own directory, to the directories it
# pulls in through 'replace' lines in its go.mod (e.g. tools/lib/cli), and to
# the inputs shared by all tools: extra/package_tool.sh and the files directly
# under tools/. Only local tags are considered: fetch them first.
#
# Exit status is 1 if any tool needs a tag, 0 otherwise.

set -e

VERBOSE=0
REF=HEAD
for arg in "$@"; do
	case "$arg" in
		-v) VERBOSE=1 ;;
		-h|--help)
			echo "Usage: $0 [-v] [ref]"
			echo "  -v   print per-tool commit lists, ready to use in a release message"
			echo "  ref  revision to check (default: HEAD)"
			exit 0 ;;
		*) REF="$arg" ;;
	esac
done

cd "$(git rev-parse --show-toplevel)"
git rev-parse --verify -q "$REF^{commit}" >/dev/null || { echo "Invalid ref: $REF" >&2; exit 2; }

# commits after $1 on $REF touching the remaining paths; merges are skipped,
# as the commits they bring in are listed on their own (and a tag placed on a
# merged branch would otherwise see the merge as a change after it)
count() { local tag=$1; shift; git rev-list --no-merges --count "$tag..$REF" -- "$@"; }
# (an empty $1 means the whole history up to $REF)
list()  { local tag=$1; shift; git log --no-merges --oneline "${tag:+$tag..}$REF" -- "$@" | sed 's/^/\t/'; }
sep=""

# where to tag: the newest relevant commit after $1 or, if it came in through a
# merged branch, the merge that brought it into $REF (the oldest commit on the
# first-parent line of $REF that contains it)
# (an empty $1 means the whole history up to $REF)
tag_at() {
	local tag=$1; shift
	local c line m
	c=$(git log --no-merges -1 --format=%H "${tag:+$tag..}$REF" -- "$@")
	line=$(git rev-list --first-parent "${tag:+$tag..}$REF")
	if grep -qx "$c" <<<"$line"; then
		m=$c
	else
		m=$(grep -Fxf <(git rev-list --ancestry-path "$c..$REF") <<<"$line" | tail -1)
	fi
	git rev-parse --short "${m:-$c}"
}

# shared inputs: packaging script and files directly under tools/
PKG_PATHS=(extra/package_tool.sh)
while read -r f; do
	PKG_PATHS+=("$f")
done < <(git ls-tree "$REF" tools/ | awk -F'\t' '$1 ~ / blob /{print $2}')

need=0
while read -r dir; do
	name=${dir#tools/}
	[ "$name" = lib ] && continue
	git cat-file -e "$REF:$dir/go.mod" 2>/dev/null || continue

	# directories pulled in via 'replace ... => ../x' in go.mod (one-line or
	# block form); paths escaping tools/ are ignored
	DEP_PATHS=()
	while read -r d; do
		DEP_PATHS+=("tools/$d")
	done < <(git show "$REF:$dir/go.mod" | sed -n 's/.*=> *\.\.\/\([^ \t]*\).*/\1/p' | grep -v '\.\.' || true)

	tag=$(git tag --merged "$REF" --list "tools/$name/*" --sort=-v:refname | grep -E "^tools/$name/[0-9]+\.[0-9]+\.[0-9]+$" | head -1 || true)
	if [ -z "$tag" ]; then
		need=1
		if [ "$VERBOSE" = 1 ]; then
			printf '%s%s changes (never tagged):\n' "$sep" "$name"; sep=$'\n'
			list "" "$dir" "${DEP_PATHS[@]}" "${PKG_PATHS[@]}"
			continue
		fi
		last=$(tag_at "" "$dir" "${DEP_PATHS[@]}" "${PKG_PATHS[@]}")
		printf '%-24s %-14s %s\n' "$name" "never tagged" "-> NEEDS TAG at $last"
		continue
	fi

	own=$(count "$tag" "$dir")
	deps=0
	[ ${#DEP_PATHS[@]} -gt 0 ] && deps=$(count "$tag" "${DEP_PATHS[@]}")
	pkg=$(count "$tag" "${PKG_PATHS[@]}")

	verdict=ok
	if [ $((own + deps + pkg)) -gt 0 ]; then
		verdict="-> NEEDS TAG at $(tag_at "$tag" "$dir" "${DEP_PATHS[@]}" "${PKG_PATHS[@]}")"
		need=1
	fi

	if [ "$VERBOSE" = 1 ]; then
		[ "$verdict" = ok ] && continue
		printf '%s%s changes since %s:\n' "$sep" "$name" "${tag##*/}"; sep=$'\n'
		list "$tag" "$dir" "${DEP_PATHS[@]}" "${PKG_PATHS[@]}"
	else
		printf '%-24s %-14s own=%s deps=%s pkg=%s  %s\n' "$name" "${tag##*/}" "$own" "$deps" "$pkg" "$verdict"
	fi
done < <(git ls-tree -d --name-only "$REF" tools/)

exit $need
