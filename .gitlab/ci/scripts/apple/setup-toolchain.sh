# shellcheck shell=bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# The Apple toolchain every macOS job uses, pinned in one place: Xcode, xcodegen and Go.
# SOURCE it (". .gitlab/ci/scripts/apple/setup-toolchain.sh"), do not run it: it exports
# DEVELOPER_DIR and PATH into the job's shell, which a child process cannot do.
#
# This replaces two GitHub pieces, .github/actions/setup-apple-toolchain (Xcode and
# xcodegen) and actions/setup-go. A GitHub-hosted macOS image has them preinstalled or
# downloads them for you. A macOS runner you register yourself has whatever its owner
# put on it, so the pins are checked, not assumed:
#
#   Xcode     One of the paths in XCODE_APP must exist and report XCODE_BUILD. The defaults
#             are the Xcode 26.6 of GitHub's macos-26 image. A runner with another Xcode:
#             set the CI variables XCODE_APP and XCODE_BUILD (a project variable beats the
#             default in .gitlab/ci/apple.yml), or XCODE_BUILD=any to skip the build pin.
#   xcodegen  downloaded from GitHub's releases, checked against a pinned sha256.
#   Go        go.mod says `go 1.27`; GitHub's setup-go took the newest 1.27.x, 1.27.4.
#             Downloaded from go.dev, checked against its published sha256.
#
# Needs: XCODE_APP, XCODE_BUILD, XCODEGEN_VERSION, XCODEGEN_SHA256. Writes only under
# $TOOLS_DIR (default: .ci-tools in the project), which the caches can hold.
# Kept free of `set -u` and `set -e` on purpose: it runs in the job's own shell.

_fail() { echo "ERROR${1:+ [$1]}: $2" >&2; return 1; }

TOOLS_DIR="${TOOLS_DIR:-$PWD/.ci-tools}"
mkdir -p "$TOOLS_DIR"

# ── Xcode ───────────────────────────────────────────────────────────────────────────
# XCODE_APP is one path or several, separated by spaces: the first that exists is used.
# Runners name the app differently (Xcode_26.6.app on GitHub's image, Xcode-26.6.0.app or
# Xcode-26.app on GitLab's hosted macOS images, whatever the owner chose on a Mac of your
# own), so the list lets one default serve more than one kind of runner.
_dev=""
for _app in $XCODE_APP; do
  if [ -d "$_app/Contents/Developer" ]; then _dev="$_app/Contents/Developer"; break; fi
done
if [ -z "$_dev" ]; then
  echo "Applications named Xcode on this runner:" >&2; ls -d /Applications/Xcode*.app >&2 || true
  _fail "Pinned Xcode missing" "none of these is on this runner: $XCODE_APP. Install one, or set the CI variable XCODE_APP to the Xcode that is there (and XCODE_BUILD to its build number, or to 'any')." || return 1
fi
export DEVELOPER_DIR="$_dev"
_version_out="$(xcodebuild -version)"
echo "$_version_out"
_got="$(printf '%s\n' "$_version_out" | awk '/^Build version/ {print $3}')"
# XCODE_BUILD pins the exact build, so a moved Xcode stops the job instead of changing the
# product. 'any' turns that check off for a runner whose Xcode you do not control, such as
# a hosted macOS image; the SDK check in check-toolchain.sh still requires the 26 SDK.
if [ "$XCODE_BUILD" = "any" ]; then
  echo "NOTE: XCODE_BUILD is 'any', so Xcode build $_got is not checked against a pin."
elif [ "$_got" != "$XCODE_BUILD" ]; then
  _fail "Xcode build mismatch" "$_dev reports build $_got, pinned $XCODE_BUILD. Set the CI variable XCODE_BUILD to $_got to accept this Xcode, or to 'any' to stop pinning." || return 1
fi

# ── xcodegen ────────────────────────────────────────────────────────────────────────
_xg_dir="$TOOLS_DIR/xcodegen-$XCODEGEN_VERSION"
if [ ! -x "$_xg_dir/xcodegen/bin/xcodegen" ]; then
  _zip="$TOOLS_DIR/xcodegen-$XCODEGEN_VERSION.zip"
  curl -fsSL --retry 5 --retry-all-errors --retry-delay 5 -o "$_zip" \
    "https://github.com/yonaskolb/XcodeGen/releases/download/$XCODEGEN_VERSION/xcodegen.zip" || return 1
  echo "$XCODEGEN_SHA256  $_zip" | shasum -a 256 -c - || return 1
  mkdir -p "$_xg_dir"
  unzip -q -o "$_zip" -d "$_xg_dir" || return 1
fi
export PATH="$_xg_dir/xcodegen/bin:$PATH"
xcodegen --version

# ── Go ──────────────────────────────────────────────────────────────────────────────
_go_version="1.27.4"
case "$(uname -m)" in
  arm64)  _go_arch="arm64"; _go_sha="91a44a2b8a716600ad94a4f143e156116620db8828086a6e3602291be9bd0bb4" ;;
  x86_64) _go_arch="amd64"; _go_sha="2b799377704ef12db39bd254995d5c348c9cc8d86562ca817724390e56c38f43" ;;
  *) _fail "" "unsupported machine $(uname -m) for the Go download" || return 1 ;;
esac
_go_root="$TOOLS_DIR/go-$_go_version"
if [ ! -x "$_go_root/go/bin/go" ]; then
  _tgz="$TOOLS_DIR/go$_go_version.darwin-$_go_arch.tar.gz"
  curl -fsSL --retry 5 --retry-all-errors --retry-delay 5 -o "$_tgz" "https://go.dev/dl/go$_go_version.darwin-$_go_arch.tar.gz" || return 1
  echo "$_go_sha  $_tgz" | shasum -a 256 -c - || return 1
  mkdir -p "$_go_root"
  tar -xzf "$_tgz" -C "$_go_root" || return 1
fi
export GOROOT="$_go_root/go"
export PATH="$GOROOT/bin:$PATH"
export GOTOOLCHAIN=local
go version
