#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Build the gomobile binding for the mobile-shared/ facade.
#
# This repo is its OWN Go module and depends on ferret-scan as an ordinary
# versioned dependency (see go.mod). The facade imports only the engine's public
# `pkg/scan`, so gomobile binds this module directly — there is no engine checkout,
# and nothing of ours is copied into a tree we do not own.
#
# It used to work the other way round: the facade needed ferret-scan's `internal/`
# packages, and Go forbids importing another module's internal/, so the build cloned
# a pinned engine commit into .engine/ and copied mobile-shared/*.go in as that
# module's `mobile` package. Engine commit aed0678 exposed the last piece the facade
# was missing (a match's surrounding text on pkg/scan.Finding — requested in
# docs/upstream-request-pkg-scan-context.md), which retired the whole arrangement.
# The engine pin now lives in go.mod/go.sum like any other dependency, so
# engine.lock, .engine/ and scripts/check-engine-lock.sh are gone.
#
# Usage: scripts/bind.sh ios|android|macos
set -euo pipefail

TARGET="${1:?usage: bind.sh ios|android|macos}"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# gomobile and gobind come from the golang.org/x/mobile version in go.mod/go.sum (go.mod
# has a `tool` directive for gomobile), so `go mod verify` covers the code generator
# that produces the shipped binary and there is no second, env-overridable pin to drift.
# Nothing is fetched at bind time: `go tool`/`go build` use the module graph as locked.
#
# gomobile looks up `gobind` on PATH. Build it from the same locked module into a
# throwaway directory placed FIRST on PATH, so a stale gobind in $GOPATH/bin can never
# be the one that runs.
GOBIND_DIR="$(mktemp -d)"
trap 'rm -rf "$GOBIND_DIR"' EXIT
( cd "$REPO_ROOT" && go build -o "$GOBIND_DIR/gobind" golang.org/x/mobile/cmd/gobind )
export PATH="$GOBIND_DIR:$PATH"
echo "==> gomobile/gobind from go.mod: $(cd "$REPO_ROOT" && go list -m golang.org/x/mobile)"

# Say which detection engine produced this artifact. The pin is in go.mod, but the
# build log is where someone looks when asking "what is in this AAR?".
ENGINE_VERSION="$(
  cd "$REPO_ROOT" && go list -m github.com/awslabs/ferret-scan/v2 2>/dev/null || echo "unknown"
)"
echo "==> Engine: $ENGINE_VERSION"

# --- Bind -------------------------------------------------------------------
# Note the package path is ./mobile-shared (this module) rather than ./mobile
# inside a checkout of the engine.
case "$TARGET" in
  ios)
    OUT="$REPO_ROOT/build-ios/Mobile.xcframework"
    rm -rf "$OUT"; mkdir -p "$(dirname "$OUT")"
    ( cd "$REPO_ROOT" && go tool gomobile bind -target=ios -o "$OUT" ./mobile-shared )
    echo "==> Built $OUT"
    ;;
  macos)
    # Native macOS slice (arm64+x86_64, lipo-merged by gomobile). Two things to
    # know about this target (see docs/macos-design.md §3):
    #   - Pass -macosversion EXPLICITLY: gomobile only sets the min-version
    #     compiler flag when the flag is present. Keep it in sync with the
    #     FerretScanMac deployment target in ios/project.yml.
    #   - The slice builds with GOOS=ios plus a `macos` build tag
    #     (go.dev/issue/52299 workaround), so `darwin && !ios` code in the
    #     engine dependency tree is EXCLUDED. The Mac test bundle's
    #     Scanner/RealDocScan tests are the permanent canary for fallout.
    OUT="$REPO_ROOT/build-macos/Mobile.xcframework"
    MACOS_MIN="${MACOS_MIN:-14.0}"
    rm -rf "$OUT"; mkdir -p "$(dirname "$OUT")"
    ( cd "$REPO_ROOT" && go tool gomobile bind -target=macos -macosversion "$MACOS_MIN" -o "$OUT" ./mobile-shared )
    echo "==> Built $OUT"
    ;;
  android)
    OUT="$REPO_ROOT/android/libs/mobile.aar"
    JAVA_PKG="${JAVA_PKG:-com.awslabs.ferretscan.gomobile}"
    API="${ANDROID_API:-24}"
    # Which ABIs to build native code for. Defaults to gomobile's own `android`,
    # meaning all four (arm, arm64, 386, amd64) — what a shippable APK needs.
    # Overridable because the generated JAVA bindings are identical for every ABI,
    # so a build that only has to COMPILE Kotlin (CodeQL analysis in CI) can bind
    # one ABI and skip ~3/4 of the cgo work. See
    # .github/actions/setup-android-build, which passes GOMOBILE_TARGET=android/arm64.
    ANDROID_TARGET="${GOMOBILE_TARGET:-android}"
    echo "==> Target ABIs: $ANDROID_TARGET"
    rm -rf "$OUT"; mkdir -p "$(dirname "$OUT")"
    ( cd "$REPO_ROOT" && go tool gomobile bind -target="$ANDROID_TARGET" -androidapi "$API" -javapkg="$JAVA_PKG" -o "$OUT" ./mobile-shared )
    echo "==> Built $OUT"
    ;;
  *) echo "unknown target: $TARGET" >&2; exit 2 ;;
esac
