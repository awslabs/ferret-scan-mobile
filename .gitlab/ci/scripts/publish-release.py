#!/usr/bin/env python3
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
"""Creates the GitLab release for the tag, or refreshes its asset links when it exists.

Usage: publish-release.py <package base URL> "<file names, space separated>"
Reads CI_API_V4_URL, CI_PROJECT_ID, CI_COMMIT_TAG, CI_JOB_TOKEN and notes.md from the job.
Standard library only: the build image has no jq or glab.
"""
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request

api = os.environ["CI_API_V4_URL"]
pid = os.environ["CI_PROJECT_ID"]
tag = os.environ["CI_COMMIT_TAG"]
token = os.environ["CI_JOB_TOKEN"]
pkg, files = sys.argv[1], sys.argv[2].split()
base = f"{api}/projects/{pid}/releases"
one = f"{base}/{urllib.parse.quote(tag, safe='')}"


def call(method, url, body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method)
    req.add_header("JOB-TOKEN", token)
    if data:
        req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return r.status, json.load(r)
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode(errors="replace")


links = [{"name": f, "url": f"{pkg}/{f}", "link_type": "package"} for f in files]
status, found = call("GET", one)
if status == 200:
    have = {l["name"] for l in found.get("assets", {}).get("links", [])}
    print(f"Release {tag} already exists: refreshing its files.")
    for l in links:
        if l["name"] in have:
            continue
        s, out = call("POST", f"{one}/assets/links", l)
        if s not in (200, 201):
            sys.exit(f"ERROR: could not link {l['name']}: {s} {out}")
        print(f"linked {l['name']}")
elif status == 404:
    notes = open("notes.md").read()
    s, out = call("POST", base, {
        "tag_name": tag, "name": tag, "description": notes,
        "assets": {"links": links},
    })
    if s not in (200, 201):
        sys.exit(f"ERROR: could not create the release: {s} {out}")
    print(f"Created release {tag}")
else:
    sys.exit(f"ERROR: could not read release {tag}: {status} {found}")
