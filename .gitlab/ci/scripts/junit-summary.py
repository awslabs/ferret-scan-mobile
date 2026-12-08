#!/usr/bin/env python3
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
"""Print a short summary of JUnit XML results into the job log.

GitHub wrote this table to the step summary. On GitLab the same results also go to the
merge request's test report (artifacts:reports:junit); this keeps the table in the log.

usage: junit-summary.py DIR
"""
import glob
import os
import sys
import xml.etree.ElementTree as ET

directory = sys.argv[1] if len(sys.argv) > 1 else "."
files = sorted(glob.glob(os.path.join(directory, "TEST-*.xml")))
if not files:
    print(f"No test results in {directory}: the run failed before tests started.")
    sys.exit(0)

tests = failures = errors = skipped = 0
bad = []
for path in files:
    root = ET.parse(path).getroot()
    tests += int(root.get("tests", 0))
    failures += int(root.get("failures", 0))
    errors += int(root.get("errors", 0))
    skipped += int(root.get("skipped", 0))
    for case in root.iter("testcase"):
        broken = case.findall("failure") + case.findall("error")
        if broken:
            cls = case.get("classname", "?").split(".")[-1]
            msg = (broken[0].get("message") or "").strip().splitlines()
            bad.append((f'{cls}.{case.get("name")}', msg[0][:160] if msg else ""))

verdict = "all passing" if not (failures or errors) else "FAILING"
print(f"## Unit tests, {verdict}")
print(f"tests={tests} failures={failures} errors={errors} skipped={skipped}")
for name, msg in bad:
    print(f"  FAILED {name}" + (f": {msg}" if msg else ""))
