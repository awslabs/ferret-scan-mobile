# Release-note fragments

A pull request that changes what a release ships adds its `CHANGELOG.md` entry here, as a
file of its own, instead of editing `CHANGELOG.md`. Two pull requests then never edit
the same file, so they never conflict. This is the same arrangement as the
[ferret-scan engine's changelog.d](https://github.com/awslabs/ferret-scan/tree/main/changelog.d).
When a `v*` release tag is pushed, `.github/workflows/changelog-promote.yml` renders
every fragment into a dated section right below `## [Unreleased]`, updates the compare
links at the bottom, and deletes the fragments in one commit on `main`. The entries
stay hand-written: the release copies every line as it is.

## When a pull request needs one

When it changes something a user runs: files under `ios/`, `macos/`, `android/` or
`mobile-shared/` (tests and test directories excluded), `go.mod`, `go.sum`, or
`scripts/bind.sh` (which builds the engine into the apps). Documentation, CI, the
other scripts, the Makefiles, and test-only changes need none.

The `CHANGELOG` check on the pull request decides and says which of your files
triggered it. If the change is real but has nothing a user would notice (a pure
refactor, say), add the `no-changelog` label instead: that records the decision on
the pull request. The label does not let a pull request edit `[Unreleased]` directly.

## The file name

`changelog.d/NNNN-slug.md`, where `NNNN` is the issue number zero-padded to four
digits and the slug is lowercase kebab-case (letters, digits and single hyphens):
for example `changelog.d/0078-places-ios.md`. Two entries for one issue take two
slugs. A pull request without an issue names the pull request instead:
`changelog.d/pr123-some-fix.md`. The directory holds `README.md` and fragment files
only.

## The content

Exactly what you would have written under `## [Unreleased]`:

1. The first line is one of these headings, copied character for character:
   - `### Added`
   - `### Changed`
   - `### Fixed`
   - `### Security`
2. Then one blank line.
3. Then one or more bullets, each starting with `- ` at column 0, its continuation
   lines indented two spaces and wrapped near 100 columns, with no blank line
   between bullets or inside one.
4. The file ends with a single newline.

Nothing else goes in the file: no title, no front matter, no second heading. An
entry that belongs under two headings is two fragments.

Match the style of the entries in `CHANGELOG.md`: a bold scope prefix, what changed
for the person upgrading, the measured numbers, and a link to the issue.

A release lists the headings in the order above and, under each heading, the
fragments in file-name order.

## Preview

```
make changelog-preview
```

prints the section the next release would add, from every fragment here (with
`X.Y.Z` and `YYYY-MM-DD` placeholders). The `CHANGELOG` check runs the same parser
on every fragment a pull request adds or edits, so a malformed fragment fails its
pull request instead of the release.

## At release time

Nothing to do. Pushing a `vX.Y.Z` tag runs `changelog promote`, which writes
`## [X.Y.Z] - YYYY-MM-DD` (this project drops the `v` in headings) below
`## [Unreleased]`, points the `[Unreleased]` compare link at the new tag, adds the
release link, and removes the fragments in one commit on `main`. The release
workflows then build and verify the tagged commit as before.
