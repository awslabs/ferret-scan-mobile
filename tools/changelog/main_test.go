// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestParseFragmentAcceptsTheDocumentedShape(t *testing.T) {
	content := "### Added\n\n" +
		"- **Places on iOS:** one tap per folder, kept between launches\n" +
		"  with the grant recorded as a security-scoped bookmark.\n" +
		"- **Second bullet:** also fine.\n"
	f, err := parseFragment("0078-places.md", content)
	if err != nil {
		t.Fatalf("valid fragment rejected: %v", err)
	}
	if f.Heading != "### Added" || len(f.Bullets) != 2 {
		t.Fatalf("heading %q, bullets %d", f.Heading, len(f.Bullets))
	}
	if !strings.Contains(f.Bullets[0], "security-scoped bookmark") {
		t.Fatalf("continuation line lost: %q", f.Bullets[0])
	}
}

func TestParseFragmentRejectsWhatItMust(t *testing.T) {
	cases := map[string]string{
		"no trailing newline":   "### Added\n\n- bullet",
		"blank line at end":     "### Added\n\n- bullet\n\n",
		"blank after heading":   "### Added\n- bullet\n",
		"two headings":          "### Added\n\n- bullet\n### Fixed\n\n- other\n",
		"unknown heading":       "### Features\n\n- bullet\n",
		"blank between bullets": "### Added\n\n- one\n\n- two\n",
		"prose under heading":   "### Added\n\nsome prose\n",
		"empty bullet":          "### Added\n\n- \n",
	}
	for name, content := range cases {
		if _, err := parseFragment("0078-x.md", content); err == nil {
			t.Errorf("%s: expected an error", name)
		}
	}
}

func TestFragmentNames(t *testing.T) {
	valid := []string{"0078-places.md", "pr123-some-fix.md", "0001-x.md"}
	invalid := []string{"78-places.md", "0078-Places.md", "0078-places.markdown", "0078-places_ios.md", "0078-.md", "pr-1-x.md", "README.md"}
	for _, n := range valid {
		if !validName(n) {
			t.Errorf("%q should be valid", n)
		}
	}
	for _, n := range invalid {
		if validName(n) {
			t.Errorf("%q should be invalid", n)
		}
	}
}

func TestRenderOrdersHeadingsAndFragments(t *testing.T) {
	fragments := []fragment{
		{name: "0002-b.md", Heading: "### Fixed", Bullets: []string{"- fixed b"}},
		{name: "0001-a.md", Heading: "### Added", Bullets: []string{"- added a"}},
		{name: "0003-c.md", Heading: "### Fixed", Bullets: []string{"- fixed c"}},
	}
	got := renderSection("0.3.0", "2026-12-03", fragments)
	want := "## [0.3.0] - 2026-12-03\n" +
		"\n### Added\n\n- added a\n" +
		"\n### Fixed\n\n- fixed b\n- fixed c\n"
	if got != want {
		t.Fatalf("render mismatch:\n--- got ---\n%s--- want ---\n%s", got, want)
	}
}

func TestUnreleasedBlockAndLegacyDetection(t *testing.T) {
	content := "# Changelog\n\n## [Unreleased]\n\nEntries live in changelog.d/.\n\n## [0.2.0] - 2026-11-29\n\n### Added\n\n- old\n"
	block, err := unreleasedBlock(content)
	if err != nil {
		t.Fatal(err)
	}
	if block != "## [Unreleased]\n\nEntries live in changelog.d/.\n" {
		t.Fatalf("block is %q", block)
	}
	lines := strings.Split(content, "\n")
	h, _ := unreleasedIndex(lines)
	next := nextReleaseIndex(lines, h)
	if legacy := legacyEntries(lines, h, next); len(legacy) != 0 {
		t.Fatalf("prose must not count as an entry: %q", legacy)
	}

	withEntry := strings.Replace(content, "Entries live in changelog.d/.\n", "Entries live in changelog.d/.\n\n- a direct edit\n", 1)
	lines = strings.Split(withEntry, "\n")
	h, _ = unreleasedIndex(lines)
	next = nextReleaseIndex(lines, h)
	if legacy := legacyEntries(lines, h, next); len(legacy) != 1 || legacy[0] != "- a direct edit" {
		t.Fatalf("direct entry not detected: %q", legacy)
	}
}

func TestPromoteInsertsSectionAndUpdatesLinks(t *testing.T) {
	content := "# Changelog\n\n## [Unreleased]\n\nEntries live in changelog.d/.\n\n## [0.2.0] - 2026-11-29\n\n### Added\n\n- old\n\n" +
		"[Unreleased]: https://github.com/awslabs/ferret-scan-mobile/compare/v0.2.0...HEAD\n" +
		"[0.2.0]: https://github.com/awslabs/ferret-scan-mobile/releases/tag/v0.2.0\n"
	fragments := []fragment{{name: "0078-places.md", Heading: "### Added", Bullets: []string{"- new"}}}
	out, err := promoteInto(content, "0.3.0", "2026-12-03", fragments)
	if err != nil {
		t.Fatal(err)
	}
	for _, want := range []string{
		"## [0.3.0] - 2026-12-03\n\n### Added\n\n- new\n",
		"[Unreleased]: https://github.com/awslabs/ferret-scan-mobile/compare/v0.3.0...HEAD\n" +
			"[0.3.0]: https://github.com/awslabs/ferret-scan-mobile/releases/tag/v0.3.0\n",
	} {
		if !strings.Contains(out, want) {
			t.Fatalf("missing %q in:\n%s", want, out)
		}
	}
	if strings.Index(out, "## [0.3.0]") > strings.Index(out, "## [0.2.0]") {
		t.Fatal("the new section must go above the previous release")
	}
}

func TestPromoteRefusesDirectEntriesAndIsIdempotent(t *testing.T) {
	withEntry := "## [Unreleased]\n\n- direct\n\n## [0.2.0] - 2026-11-29\n"
	if _, err := promoteInto(withEntry, "0.3.0", "2026-12-03",
		[]fragment{{name: "0001-x.md", Heading: "### Added", Bullets: []string{"- x"}}}); err == nil {
		t.Fatal("a direct entry under [Unreleased] must stop the promotion")
	}
	already := "## [Unreleased]\n\n## [0.3.0] - 2026-12-03\n\n### Added\n\n- new\n"
	out, err := promoteInto(already, "0.3.0", "2026-12-03", nil)
	if err != nil || out != already {
		t.Fatalf("re-run must be a no-op, got %q, %v", out, err)
	}
}

func TestRequiresNote(t *testing.T) {
	yes := []string{"ios/FerretScan/Places.swift", "macos/FerretScanMac/MacPlaces.swift", "android/app/src/main/java/X.kt", "mobile-shared/finder.go", "go.mod", "scripts/bind.sh"}
	no := []string{"ios/FerretScanTests/PlacesTests.swift", "macos/FerretScanMacTests/MacPlacesTests.swift", "ios/FerretScanUITests/PlacesUITests.swift", "android/app/src/test/java/XTest.kt", "README.md", "docs/backlog.md", ".github/workflows/tests-apple.yml", "tools/changelog/main.go", "Makefile.ios"}
	for _, p := range yes {
		if !requiresNote(p) {
			t.Errorf("%s should need a note", p)
		}
	}
	for _, p := range no {
		if requiresNote(p) {
			t.Errorf("%s should not need a note", p)
		}
	}
}

func TestReadFragmentsSkipsReadmeAndRejectsStrays(t *testing.T) {
	dir := t.TempDir()
	write := func(name, body string) {
		if err := os.WriteFile(filepath.Join(dir, name), []byte(body), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	write("README.md", "the rules\n")
	write("0001-a.md", "### Added\n\n- a\n")
	frags, err := readFragments(dir)
	if err != nil || len(frags) != 1 {
		t.Fatalf("frags=%d err=%v", len(frags), err)
	}
	write("stray.txt", "not a fragment\n")
	if _, err := readFragments(dir); err == nil {
		t.Fatal("a stray file must be refused, not skipped")
	}
}
