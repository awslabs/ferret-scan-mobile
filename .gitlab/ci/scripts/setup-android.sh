#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Installs the JDK and the Android SDK/NDK for the Android jobs, on a plain Linux
# image that has Go (the golang image). This replaces the GitHub composite action
# .github/actions/setup-android-build, which leaned on GitHub-hosted runners that ship
# an Android SDK; a plain container runner ships nothing, so everything is installed
# here and checked against a digest before it is used.
#
# Run it with:   bash .gitlab/ci/scripts/setup-android.sh
# It expects JAVA_HOME and ANDROID_HOME from .gitlab/ci/android.yml, and installs into
# them. The job puts them on PATH itself (a child script cannot change its parent's).
#
# Each download is pinned: Corretto by sha256 (published by Amazon next to the release),
# the command-line tools by the sha256 recorded when its sha1 matched the one in
# Google's repository manifest (repository2-3.xml). sdkmanager then checks the
# platform, build-tools and NDK archives against the checksums in that manifest itself.
#
# Pins to bump together when they age out: CORRETTO_*, CMDLINE_*, and the three SDK
# packages below. The NDK is the one GitHub's runner image preinstalled and the build
# used (27.3.13750724); the 30.0 beta named in the old action was only its fallback.
set -euo pipefail

: "${JAVA_HOME:?JAVA_HOME is not set}"
: "${ANDROID_HOME:?ANDROID_HOME is not set}"

# What this runner gives the job. A slow Gradle build is read against these numbers.
echo "Runner resources: nproc=$(nproc) memory.max=$(cat /sys/fs/cgroup/memory.max 2>/dev/null || echo n/a) cpu.max=$(cat /sys/fs/cgroup/cpu.max 2>/dev/null || echo n/a)"
free -m 2>/dev/null | head -2 || true

CORRETTO_VERSION="21.0.13.1.2"
CORRETTO_SHA256="2aaa2a9a43143b20ff0b28c8d0da27407b97dc40b160d9a2f60a26965815e948"
CMDLINE_ZIP="commandlinetools-linux-17093898_latest.zip"
CMDLINE_SHA256="c71a5ad028f8cd0ed744b0876beb0007f93d082a7ba3e215685bb2b6420da9d3"
SDK_PACKAGES=("platforms;android-36" "build-tools;36.0.0" "ndk;27.3.13750724")

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fetch() {  # fetch URL DEST SHA256
  curl -fsSL --retry 5 --retry-all-errors --retry-delay 5 -o "$2" "$1"
  echo "$3  $2" | sha256sum -c - >/dev/null
  echo "==> verified $(basename "$2")"
}

unzip_py() {  # unzip_py ZIP DEST   (the golang image has no unzip)
  python3 - "$1" "$2" <<'PY'
import os, stat, sys, zipfile
src, dest = sys.argv[1:3]
with zipfile.ZipFile(src) as z:
    for info in z.infolist():
        z.extract(info, dest)
        mode = info.external_attr >> 16
        if mode:  # keep the executable bits zipfile drops
            os.chmod(os.path.join(dest, info.filename), stat.S_IMODE(mode))
PY
}

# ── JDK ─────────────────────────────────────────────────────────────────────────────
# Must satisfy android/gradle/gradle-daemon-jvm.properties (toolchainVersion=21), or
# Gradle stops to provision its own JDK.
if [ ! -x "$JAVA_HOME/bin/java" ]; then
  fetch "https://corretto.aws/downloads/resources/${CORRETTO_VERSION}/amazon-corretto-${CORRETTO_VERSION}-linux-x64.tar.gz" \
        "$WORK/corretto.tar.gz" "$CORRETTO_SHA256"
  mkdir -p "$JAVA_HOME"
  tar -xzf "$WORK/corretto.tar.gz" -C "$JAVA_HOME" --strip-components=1
fi
"$JAVA_HOME/bin/java" -version 2>&1 | head -1

# ── Android SDK ─────────────────────────────────────────────────────────────────────
SDKMANAGER="$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager"
if [ ! -x "$SDKMANAGER" ]; then
  fetch "https://dl.google.com/android/repository/${CMDLINE_ZIP}" "$WORK/cmdline.zip" "$CMDLINE_SHA256"
  mkdir -p "$ANDROID_HOME/cmdline-tools"
  unzip_py "$WORK/cmdline.zip" "$WORK/cmdline"
  mv "$WORK/cmdline/cmdline-tools" "$ANDROID_HOME/cmdline-tools/latest"
fi

# The Android SDK licences have to be accepted for sdkmanager to install anything; the
# GitHub action (android-actions/setup-android) did the same on every run.
yes | "$SDKMANAGER" --licenses >/dev/null 2>&1 || true
"$SDKMANAGER" --install "${SDK_PACKAGES[@]}" 2>&1 | grep -vE '^\[=*[ =]*\]|^\s*$' | tail -12

export ANDROID_NDK_HOME="$ANDROID_HOME/ndk/27.3.13750724"
[ -d "$ANDROID_NDK_HOME" ] || { echo "NDK missing at $ANDROID_NDK_HOME" >&2; exit 1; }
echo "==> NDK: $ANDROID_NDK_HOME"
