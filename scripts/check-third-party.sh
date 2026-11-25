#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Fail when THIRD-PARTY disagrees with go.mod about the Go modules the shipped
# binding links.
#
# The linked set is `go list -deps ./mobile-shared` (the facade's real build
# closure, which is what THIRD-PARTY documents), with each module's version taken
# from the module graph that go.mod/go.sum resolve. Checked in both directions:
#   - a linked module missing from THIRD-PARTY, or listed at a different version;
#   - a module listed in THIRD-PARTY that is no longer linked.
# The engine itself (github.com/awslabs/ferret-scan) is described in THIRD-PARTY's
# prose, not listed as a third-party entry, so it is excluded.
# The "Build-time dependencies" section (Gradle / SwiftPM) is not Go and is skipped.
#
# Needs only `go` and `awk`; reads no network when the module cache is warm.
set -euo pipefail

cd "$(dirname "$0")/.."

self=$(go list -m)

linked=$(go list -deps -f '{{if .Module}}{{.Module.Path}} {{.Module.Version}}{{end}}' ./mobile-shared \
  | awk -v self="$self" 'NF == 2 && $1 != self && $1 !~ /^github.com\/awslabs\/ferret-scan\// ' | sort -u)

# Entries look like: ** module/path (vX.Y.Z) - https://...   (licence listing lines).
# NOTICE-block entries ("... - NOTICE") repeat a module already listed, so only the
# "- https://" form is read.
listed=$(awk '/^Build-time dependencies/ { exit }
  /^\*\* [^ ]+ \(v[^)]*\) - https:\/\// {
    v = $3; gsub(/[()]/, "", v); print $2, v
  }' THIRD-PARTY | sort -u)

status=0
while read -r mod ver; do
  [ -n "$mod" ] || continue
  have=$(awk -v m="$mod" '$1 == m { print $2 }' <<<"$listed")
  if [ -z "$have" ]; then
    echo "THIRD-PARTY is missing linked module: $mod $ver" >&2
    status=1
  elif [ "$have" != "$ver" ]; then
    echo "THIRD-PARTY lists $mod $have but go.mod resolves $ver" >&2
    status=1
  fi
done <<<"$linked"

while read -r mod ver; do
  [ -n "$mod" ] || continue
  if ! awk -v m="$mod" '$1 == m { f = 1 } END { exit !f }' <<<"$linked"; then
    echo "THIRD-PARTY lists $mod $ver but it is not linked into ./mobile-shared" >&2
    status=1
  fi
done <<<"$listed"

if [ "$status" -ne 0 ]; then
  echo "Regenerate the Go list in THIRD-PARTY (see its header) after changing go.mod." >&2
  exit "$status"
fi
echo "THIRD-PARTY matches the linked Go closure ($(wc -l <<<"$linked" | tr -d ' ') modules)."
