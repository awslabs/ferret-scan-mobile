#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Promotes changelog.d/ fragments into CHANGELOG.md and pushes the result to the default
# branch: the two steps of .github/workflows/changelog-promote.yml.
#
# Inputs (see .gitlab/ci/changelog.yml):
#   CI_COMMIT_TAG     the release tag, in a tag pipeline
#   PROMOTE_TAG       the tag to promote, in a manual pipeline
#   PROMOTE_BRANCH    the branch to write to (default: the default branch)
#   PROMOTE_PUSH_TOKEN  optional project/personal access token with write_repository
#
# Which credential pushes: PROMOTE_PUSH_TOKEN when the project has one, else the job's own
# short-lived token. GitLab refuses a job token's push unless the project setting
# "Allow Git push requests to the repository" (CI/CD > Job token permissions) is on, and
# it is off by default. When the push is refused the job ends with exit code 42, which
# the pipeline shows as a warning, not a pass: the CHANGELOG was NOT updated, and the
# log says the one thing to change.
set -euo pipefail

TAG="${CI_COMMIT_TAG:-${PROMOTE_TAG:-}}"
BRANCH="${PROMOTE_BRANCH:-$CI_DEFAULT_BRANCH}"
[ -n "$TAG" ] || { echo "ERROR: no tag to promote (CI_COMMIT_TAG and PROMOTE_TAG are empty)" >&2; exit 1; }

# The default clone is shallow and sits at the tag. The promotion happens on the branch.
git fetch --quiet origin "+refs/heads/${BRANCH}:refs/remotes/origin/${BRANCH}"
git checkout --quiet -B "$BRANCH" "origin/${BRANCH}"

go run ./tools/changelog promote -dir changelog.d -changelog CHANGELOG.md -tag "$TAG"

if git diff --quiet CHANGELOG.md changelog.d; then
  echo "No changelog change to push (idempotent re-run, or nothing collected)."
  exit 0
fi

git config user.name "gitlab-ci"
git config user.email "gitlab-ci@noreply.${CI_SERVER_HOST}"
git add -- CHANGELOG.md changelog.d
git commit --quiet -m "chore(changelog): promote [Unreleased] to ${TAG} [skip ci]"

HOST_AND_PATH="${CI_REPOSITORY_URL#*@}"   # CI_REPOSITORY_URL carries the job token as the user
if [ -n "${PROMOTE_PUSH_TOKEN:-}" ]; then
  PUSH_URL="https://oauth2:${PROMOTE_PUSH_TOKEN}@${HOST_AND_PATH}"
  echo "Pushing with PROMOTE_PUSH_TOKEN."
else
  PUSH_URL="$CI_REPOSITORY_URL"
  echo "Pushing with the job token."
fi

for attempt in 1 2 3 4 5; do
  if OUT="$(git push "$PUSH_URL" "HEAD:refs/heads/${BRANCH}" 2>&1)"; then
    echo "$OUT" | sed -E 's#(https://[^:@/ ]+:)[^@ ]+@#\1***@#g'
    echo "Promoted ${TAG} on ${BRANCH}."
    exit 0
  fi
  echo "$OUT" | sed -E 's#(https://[^:@/ ]+:)[^@ ]+@#\1***@#g'
  if grep -qiE "not allowed|denied|403|forbidden|protected branch|unauthorized" <<<"$OUT"; then
    cat >&2 <<EOF

The push to ${BRANCH} was refused, so CHANGELOG.md was NOT updated for ${TAG}.
Either add a project access token with write_repository (Maintainer role, so it may push
to a protected branch) as the masked CI variable PROMOTE_PUSH_TOKEN, or turn on
Settings > CI/CD > Job token permissions > "Allow Git push requests to the repository".
Then run this job again: it is safe to repeat.
EOF
    exit 42
  fi
  echo "push rejected (attempt ${attempt}); rebasing onto current ${BRANCH}"
  git pull --quiet --rebase "$PUSH_URL" "$BRANCH"
done
echo "ERROR: could not push the promoted CHANGELOG.md after 5 attempts" >&2
exit 1
