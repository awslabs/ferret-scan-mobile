#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Fails when the release tag is not v + MARKETING_VERSION from ios/project.yml.
#
# Carried over from the step "Check the tag matches MARKETING_VERSION" of the build-ios job in
# .github/workflows/release-apple.yml, with only the GitHub-specific parts changed (annotations,
# the step summary, the temp folder). Needs TAG.
set -euo pipefail
VERSION=$(awk -F'"' '/^[[:space:]]*MARKETING_VERSION:/ {print $2; exit}' ios/project.yml)
echo "tag=$TAG  MARKETING_VERSION=$VERSION"
if [ "v$VERSION" != "$TAG" ]; then
  echo "ERROR [Tag/version mismatch]: Tag $TAG but ios/project.yml says MARKETING_VERSION $VERSION. Bump project.yml in a pull request first, then tag v$VERSION (CONTRIBUTING.md, Cutting a release)." >&2
  exit 1
fi
