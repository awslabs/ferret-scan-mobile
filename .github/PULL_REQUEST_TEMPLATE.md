## What and why

<!-- One line per change. Link the issue if there is one. -->

## How it was tested

<!-- Commands you ran and their result. Say plainly what you did NOT run. -->

## Checklist

- [ ] No real sensitive data (PII, credentials, keys, customer files) in code, tests, fixtures, logs or screenshots
- [ ] Changes respect the invariants in `SPEC.md` §7 (on-device only, masked by default, no reimplemented detection)
- [ ] Tests added or updated; a release-note fragment added under `changelog.d/` (or the `no-changelog` label on this PR)
- [ ] If the engine or a Go dependency changed: `scripts/check-third-party.sh` passes and the engine pin is moved in every place listed in `CONTRIBUTING.md`
- [ ] Not a security vulnerability fix that should be reported privately first (see `SECURITY.md`)

By submitting this pull request, I confirm that my contribution is made under the
terms of the Apache-2.0 license.
