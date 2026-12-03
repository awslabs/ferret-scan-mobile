# Repo-level helpers. The platform builds keep their own Makefile.<platform>.
#
# CHANGELOG entries live one per pull request in changelog.d/ so that two open
# pull requests never edit the same file. `make changelog-preview` prints the
# section the next release would add.

.PHONY: changelog-preview changelog-check

changelog-preview:
	go run ./tools/changelog preview -dir changelog.d

changelog-check:
	go run ./tools/changelog check -dir changelog.d -changelog CHANGELOG.md -base-ref origin/main
