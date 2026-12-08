#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Checks that the committed Gradle wrapper JAR is the one Gradle published for the
# version in gradle-wrapper.properties. A swapped wrapper JAR runs as the first thing in
# every build, so it is checked before anything runs it. This is the job of the GitHub
# action gradle/actions/wrapper-validation, done directly against Gradle's own checksum.
#
# The distribution itself is checked by Gradle: gradle-wrapper.properties pins its
# sha256 (distributionSha256Sum) and the wrapper refuses a download that differs.
set -euo pipefail

PROPS="android/gradle/wrapper/gradle-wrapper.properties"
JAR="android/gradle/wrapper/gradle-wrapper.jar"

VERSION="$(sed -nE 's#^distributionUrl=.*/gradle-([0-9.]+)-(bin|all)\.zip$#\1#p' "$PROPS" | head -1)"
[ -n "$VERSION" ] || { echo "ERROR: cannot read the Gradle version from $PROPS" >&2; exit 1; }

PUBLISHED="$(curl -fsSL --retry 5 --retry-all-errors --retry-delay 5 \
  "https://services.gradle.org/distributions/gradle-${VERSION}-wrapper.jar.sha256" | tr -d '[:space:]')"
ACTUAL="$(sha256sum "$JAR" | cut -d' ' -f1)"

echo "Gradle ${VERSION}: published wrapper JAR sha256 ${PUBLISHED}"
echo "Gradle ${VERSION}: committed wrapper JAR sha256 ${ACTUAL}"
if [ "$PUBLISHED" != "$ACTUAL" ]; then
  echo "ERROR: the committed gradle-wrapper.jar is not the one Gradle published for ${VERSION}" >&2
  exit 1
fi
echo "OK: the wrapper JAR matches Gradle's published checksum."
