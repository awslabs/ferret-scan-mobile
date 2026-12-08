# shellcheck shell=bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Picks the newest available iPhone simulator whose iOS runtime is not newer than the
# iOS SDK in the selected Xcode, boots it, and exports SIM_UDID and TEST_DESTINATION.
# SOURCE it (". .gitlab/ci/scripts/apple/pick-simulator.sh"): the exports are for the
# job's shell.
#
# The picking is the step "Pick and boot a simulator" of tests-apple.yml, unchanged: the
# only difference is that it exports instead of writing to $GITHUB_ENV. Kept free of
# `set -e` and `set -u` because it runs in the job's own shell.

_fail() { echo "ERROR: $1" >&2; return 1; }

_sdk="$(xcrun --sdk iphonesimulator --show-sdk-version)" || return 1
_tmp="${TMPDIR:-/tmp}"
xcrun simctl list devices available -j > "$_tmp/sims.json" || return 1
_pick="$(SDK="$_sdk" python3 - "$_tmp/sims.json" <<'PY' || true
import json, os, re, sys
want = tuple(int(x) for x in os.environ["SDK"].split(".")[:2])
devs = json.load(open(sys.argv[1]))["devices"]
def ver(key):
    m = re.search(r"\.iOS-(\d+)-(\d+)", key)
    return (int(m.group(1)), int(m.group(2))) if m else None
runtimes = sorted((v, k) for k in devs if (v := ver(k)) and v <= want)
for v, k in reversed(runtimes):
    for d in devs[k]:
        if d.get("isAvailable") and d["name"].startswith("iPhone"):
            print(d["udid"], ".".join(map(str, v)), d["name"], sep="\t")
            sys.exit(0)
sys.exit(1)
PY
)"
if [ -z "$_pick" ]; then
  echo "ERROR: no iPhone simulator on an iOS runtime <= the $_sdk SDK on this runner" >&2
  xcrun simctl list runtimes
  xcrun simctl list devices available | head -40
  return 1
fi
IFS=$'\t' read -r _udid _runtime _name <<< "$_pick"
echo "Using simulator: $_name ($_udid), iOS $_runtime, SDK $_sdk"
export SIM_UDID="$_udid"
export TEST_DESTINATION="platform=iOS Simulator,id=$_udid"
time xcrun simctl bootstatus "$_udid" -b
