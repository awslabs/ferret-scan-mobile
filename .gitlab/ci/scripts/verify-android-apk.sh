#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Checks what telemetry posture a built APK actually carries, by reading the
# TelemetryDeckAppID meta-data out of its manifest. This is the "Verify the injection
# landed" step of release-android.yml and the "Verify the telemetry posture" step of
# test-build-android.yml, which differ only in whether telemetry was asked for.
#
#   verify-android-apk.sh APK_DIR WANT_TELEMETRY
#
#   WANT_TELEMETRY=true   telemetry is wanted: with a secret in
#                         TELEMETRY_DECK_APP_ID_ANDROID the APK must carry exactly that
#                         id (never empty, never the all-zeros placeholder); without
#                         one the APK must be dormant (empty id)
#   WANT_TELEMETRY=false  the APK must be dormant whatever the secret is
#
# The release build passes true: it uses the secret whenever it is there.
# Needs ANDROID_HOME (aapt2 lives in its build-tools). Prints the posture on the last
# line as "POSTURE=..." so the caller can reuse it.
set -euo pipefail

APK_DIR="${1:?usage: verify-android-apk.sh APK_DIR true|false}"
WANT="${2:?usage: verify-android-apk.sh APK_DIR true|false}"
SECRET="${TELEMETRY_DECK_APP_ID_ANDROID:-}"

fail() { echo "ERROR [$1]: $2" >&2; exit 1; }

APK="$(find "$APK_DIR" -maxdepth 1 -name '*.apk' | head -1)"
[ -n "$APK" ] || fail "No APK" "no APK under $APK_DIR"
echo "APK: $APK"

AAPT2="$(find "$ANDROID_HOME/build-tools" -maxdepth 2 -name aapt2 -type f | sort -V | tail -1)"
[ -n "$AAPT2" ] || fail "No aapt2" "not found under $ANDROID_HOME/build-tools"

DUMP="$("$AAPT2" dump xmltree --file AndroidManifest.xml "$APK")"
# A here-string, not `printf | grep -q`: grep -q quits at the first match, printf then gets
# SIGPIPE, and under pipefail that reads as "not found" on a large manifest.
grep -q 'TelemetryDeckAppID' <<< "$DUMP" \
  || fail "Meta-data missing" "the APK manifest carries no TelemetryDeckAppID meta-data at all"

BAKED="$(grep -A5 'TelemetryDeckAppID' <<< "$DUMP" \
          | grep -m1 ':value' \
          | grep -o '="[^"]*"' | head -1 \
          | sed 's/^="//; s/"$//' || echo "__EXTRACT_FAILED__")"
[ "$BAKED" != "__EXTRACT_FAILED__" ] \
  || fail "Unreadable manifest" "found the meta-data name but could not read its value"

if [ "$WANT" = "true" ] && [ -n "$SECRET" ]; then
  [ -n "$BAKED" ] \
    || fail "Injection failed" "a secret was provided but the APK's TelemetryDeckAppID is empty; the Gradle property did not take"
  [ "$BAKED" != "00000000-0000-0000-0000-000000000000" ] \
    || fail "Placeholder ID" "the APK carries the all-zeros placeholder from telemetry.properties.example, not a real App ID"
  [ "$BAKED" = "$SECRET" ] \
    || fail "Mismatch" "the APK's TelemetryDeckAppID does not match the secret"
  echo "OK: injection verified (${#BAKED} chars, matches the secret)."
  echo "POSTURE=LIVE: telemetry active"
else
  [ -z "$BAKED" ] \
    || fail "Unexpected ID" "no telemetry was wanted or no secret was provided, but the APK carries a non-empty TelemetryDeckAppID; something is injecting an id outside this pipeline"
  echo "OK: the APK is dormant (empty TelemetryDeckAppID)."
  echo "POSTURE=DORMANT: no App ID in this APK, nothing will be transmitted"
fi
