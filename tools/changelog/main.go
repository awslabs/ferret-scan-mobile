// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

// Command changelog keeps CHANGELOG.md merge-conflict-free.
//
// A pull request that changes what a release ships writes its CHANGELOG entry as
// its own file under changelog.d/ (one heading, one or more bullets), instead of
// editing CHANGELOG.md. Two pull requests then never edit the same file, so they
// never conflict (the same arrangement as the ferret-scan engine's changelog.d,
// issue awslabs/ferret-scan#821). When a `v*` tag is pushed,
// .github/workflows/changelog-promote.yml runs `changelog promote`, which renders
// the fragments into a dated section under `## [Unreleased]`, updates the compare
// links, and deletes the fragments in one commit on main. `changelog check` runs
// on every pull request: it validates the fragments and refuses a direct edit of
// the [Unreleased] block, which is what made two open PRs conflict.
//
// Subcommands:
//
//	changelog check   [-dir changelog.d] [-changelog CHANGELOG.md] [-base-ref origin/main]
//	changelog preview [-dir changelog.d]
//	changelog promote -tag vX.Y.Z [-date YYYY-MM-DD] [-dir changelog.d] [-changelog CHANGELOG.md]
//
// The tag is `vX.Y.Z`; this project's headings are written without the v
// (`## [0.2.0] - 2026-11-29`), so the renderer drops it.
package main

import (
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"time"
)

// headingOrder is the canonical list, in the order a release section lists it,
// matching the headings CHANGELOG.md has used since 0.2.0.
var headingOrder = []string{"### Added", "### Changed", "### Fixed", "### Security"}

var (
	// NNNN is an issue number (four digits, zero-padded); prNNN is a pull request
	// without one. Both are followed by a lowercase kebab-case slug.
	namePattern = regexp.MustCompile(`^(?:[0-9]{4}|pr[0-9]+)-[a-z0-9]+(?:-[a-z0-9]+)*\.md$`)
	tagPattern  = regexp.MustCompile(`^v[0-9]+\.[0-9]+\.[0-9]+$`)
	testDir     = regexp.MustCompile(`(?i)(^|/)(tests?|uitests?)(/|$)`)
	unreleased  = "## [Unreleased]"
)

type fragment struct {
	name    string
	Heading string
	// bullets are kept verbatim, including continuation lines.
	Bullets []string
}

type section struct {
	Heading string
	Bullets []string
}

func main() {
	if len(os.Args) < 2 {
		usage()
	}
	var err error
	switch os.Args[1] {
	case "check":
		err = runCheck(os.Args[2:])
	case "preview":
		err = runPreview(os.Args[2:])
	case "promote":
		err = runPromote(os.Args[2:])
	default:
		usage()
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "changelog:", err)
		os.Exit(1)
	}
}

func usage() {
	fmt.Fprintln(os.Stderr, "usage: changelog check|preview|promote [flags]")
	os.Exit(2)
}

func newFlags(name string) *flag.FlagSet {
	fs := flag.NewFlagSet(name, flag.ContinueOnError)
	fs.SetOutput(os.Stderr)
	return fs
}

// ---------------------------------------------------------------------------
// Fragments

func validName(name string) bool { return namePattern.MatchString(name) }

func validHeading(h string) bool {
	for _, want := range headingOrder {
		if h == want {
			return true
		}
	}
	return false
}

func isBullet(line string) bool {
	return strings.HasPrefix(line, "- ") && strings.TrimSpace(line[2:]) != ""
}

func isContinuation(line string) bool {
	return strings.HasPrefix(line, "  ") && strings.TrimSpace(line) != ""
}

// parseFragment parses one file. The grammar is deliberately narrow: a heading on
// line 1, one blank line, then bullets with two-space continuation lines and one
// trailing newline. A note that belongs under two headings is two fragments.
func parseFragment(name, content string) (fragment, error) {
	f := fragment{name: name}
	fail := func(line int, format string, args ...any) (fragment, error) {
		return fragment{}, fmt.Errorf("%s:%d: %s", name, line, fmt.Sprintf(format, args...))
	}
	if strings.HasPrefix(content, "\uFEFF") {
		return fail(1, "the file starts with a byte-order mark; save it without one")
	}
	if !strings.HasSuffix(content, "\n") {
		return fail(1, "the file must end with a newline")
	}
	if strings.HasSuffix(content, "\n\n") {
		return fail(1, "the file must end with a single newline, not a blank line")
	}
	lines := strings.Split(strings.TrimSuffix(content, "\n"), "\n")
	if len(lines) < 3 {
		return fail(1, "a fragment is a heading, one blank line and at least one bullet")
	}
	if !validHeading(lines[0]) {
		return fail(1, "%q is not one of the canonical headings: %s", lines[0], strings.Join(headingOrder, ", "))
	}
	f.Heading = lines[0]
	if lines[1] != "" {
		return fail(2, "the heading must be followed by one blank line, then the first bullet")
	}
	body := lines[2:]
	for i := 0; i < len(body); {
		if !isBullet(body[i]) {
			if strings.HasPrefix(body[i], "### ") || strings.HasPrefix(body[i], "## ") {
				return fail(i+3, "a second heading; a fragment holds one, so put this entry in a fragment of its own")
			}
			if body[i] == "" {
				return fail(i+3, "a blank line; bullets run together with no blank lines, and the file ends after the last one")
			}
			return fail(i+3, "expected a bullet starting with \"- \" at column 0, got %q", body[i])
		}
		start := i
		i++
		for i < len(body) && isContinuation(body[i]) {
			i++
		}
		f.Bullets = append(f.Bullets, strings.Join(body[start:i], "\n"))
	}
	if len(f.Bullets) == 0 {
		return fail(3, "the heading must be followed by at least one bullet")
	}
	return f, nil
}

// readFragments parses every file in dir except README.md. A directory with no
// fragments is fine; a file with a bad name or a bad format is not.
func readFragments(dir string) ([]fragment, error) {
	entries, err := os.ReadDir(dir)
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	var out []fragment
	for _, entry := range entries {
		if entry.Name() == "README.md" {
			continue
		}
		if entry.IsDir() {
			return nil, fmt.Errorf("%s is a directory; changelog.d holds README.md and fragment files only", filepath.Join(dir, entry.Name()))
		}
		if !validName(entry.Name()) {
			return nil, fmt.Errorf("%s: name must be NNNN-slug.md (issue) or prNNN-slug.md (a PR without an issue), lowercase kebab-case", filepath.Join(dir, entry.Name()))
		}
		data, err := os.ReadFile(filepath.Join(dir, entry.Name()))
		if err != nil {
			return nil, err
		}
		f, err := parseFragment(entry.Name(), string(data))
		if err != nil {
			return nil, err
		}
		out = append(out, f)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].name < out[j].name })
	return out, nil
}

// renderSection renders one release section. Headings appear in headingOrder,
// and fragments under each heading in file-name order, exactly as written.
func renderSection(version, date string, fragments []fragment) string {
	var b strings.Builder
	fmt.Fprintf(&b, "## [%s] - %s\n", version, date)
	for _, heading := range headingOrder {
		var bullets []string
		for _, f := range fragments {
			if f.Heading == heading {
				bullets = append(bullets, f.Bullets...)
			}
		}
		if len(bullets) == 0 {
			continue
		}
		fmt.Fprintf(&b, "\n%s\n\n", heading)
		for _, bullet := range bullets {
			fmt.Fprintf(&b, "%s\n", bullet)
		}
	}
	return b.String()
}

// ---------------------------------------------------------------------------
// The [Unreleased] block

func unreleasedIndex(lines []string) (int, error) {
	for i, line := range lines {
		if line == unreleased {
			return i, nil
		}
	}
	return -1, fmt.Errorf("%s has no %q heading; refusing to guess where the release section goes", "CHANGELOG.md", unreleased)
}

func nextReleaseIndex(lines []string, from int) int {
	for i := from + 1; i < len(lines); i++ {
		if strings.HasPrefix(lines[i], "## [") {
			return i
		}
	}
	return len(lines)
}

// unreleasedBlock returns [Unreleased] through the line before the next release
// heading. It is what a PR must not change.
func unreleasedBlock(content string) (string, error) {
	lines := strings.Split(content, "\n")
	i, err := unreleasedIndex(lines)
	if err != nil {
		return "", err
	}
	j := nextReleaseIndex(lines, i)
	return strings.Join(lines[i:j], "\n"), nil
}

// entryShaped is the engine's rule for a line that is a changelog entry: a
// heading, a list item, or an indented line. Prose does not count, which is what
// lets the explanatory paragraph stay under [Unreleased] between releases.
var orderedItem = regexp.MustCompile(`^[0-9]+[.)]( |$)`)

func entryShaped(line string) bool {
	switch {
	case strings.HasPrefix(line, "#"):
		return true
	case strings.HasPrefix(line, "- ") || strings.HasPrefix(line, "* ") || strings.HasPrefix(line, "+ "):
		return true
	case orderedItem.MatchString(line):
		return true
	case strings.HasPrefix(line, " ") || strings.HasPrefix(line, "\t"):
		return strings.TrimSpace(line) != ""
	}
	return false
}

// legacyEntries returns the entry-shaped lines under [Unreleased]. The check
// fails a PR that adds them; promotion refuses to run while any are present, so
// a release can never silently drop a note.
func legacyEntries(lines []string, heading, next int) []string {
	var out []string
	for i := heading + 1; i < next; i++ {
		if entryShaped(lines[i]) {
			out = append(out, lines[i])
		}
	}
	return out
}

// addedEntries returns the lines in head that are not in base, comparing each
// line's multiplicity. Removing entries (the migration to fragments, or moving
// one into a fragment) is allowed; adding or editing one is not.
func addedEntries(base, head []string) []string {
	counts := make(map[string]int, len(base))
	for _, line := range base {
		counts[line]++
	}
	var added []string
	for _, line := range head {
		if counts[line] > 0 {
			counts[line]--
			continue
		}
		added = append(added, line)
	}
	return added
}

var unreleasedRef = regexp.MustCompile(`^\[Unreleased\]:\s*(\S+?)/compare/\S+\.\.\.HEAD\s*$`)

// updateLinks points [Unreleased] at the new tag and adds the version's release
// link below it, leaving every other reference untouched.
func updateLinks(lines []string, version string) ([]string, error) {
	hasVersion := false
	for _, line := range lines {
		if strings.HasPrefix(line, "["+version+"]:") {
			hasVersion = true
		}
	}
	out := make([]string, 0, len(lines)+1)
	found := false
	for _, line := range lines {
		if m := unreleasedRef.FindStringSubmatch(line); m != nil {
			base := m[1]
			out = append(out, fmt.Sprintf("[Unreleased]: %s/compare/v%s...HEAD", base, version))
			if !hasVersion {
				out = append(out, fmt.Sprintf("[%s]: %s/releases/tag/v%s", version, base, version))
			}
			found = true
			continue
		}
		out = append(out, line)
	}
	if !found {
		return nil, fmt.Errorf("no [Unreleased] compare link at the bottom of CHANGELOG.md to update")
	}
	return out, nil
}

func releaseHeading(version string) string { return "## [" + version + "]" }

// promoteInto renders the fragments into a dated section below the
// [Unreleased] prose and updates the links. It returns the new file content.
func promoteInto(content, version, date string, fragments []fragment) (string, error) {
	if !validVersion(version) {
		return "", fmt.Errorf("version %q is not X.Y.Z", version)
	}
	if strings.Contains(content, releaseHeading(version)+" ") || strings.Contains(content, releaseHeading(version)+"\n") {
		return content, nil // idempotent re-run
	}
	lines := strings.Split(content, "\n")
	h, err := unreleasedIndex(lines)
	if err != nil {
		return "", err
	}
	next := nextReleaseIndex(lines, h)
	if legacy := legacyEntries(lines, h, next); len(legacy) > 0 {
		return "", fmt.Errorf("CHANGELOG.md still has %d old-style line(s) under [Unreleased] (first: %q); move them into changelog.d/ first", len(legacy), legacy[0])
	}
	section := renderSection(version, date, fragments)
	sectionLines := strings.Split(strings.TrimSuffix(section, "\n"), "\n")
	sectionLines = append(sectionLines, "") // blank line before the next release heading
	out := make([]string, 0, len(lines)+len(sectionLines))
	out = append(out, lines[:next]...)
	out = append(out, sectionLines...)
	out = append(out, lines[next:]...)
	out, err = updateLinks(out, version)
	if err != nil {
		return "", err
	}
	return strings.Join(out, "\n"), nil
}

func validVersion(v string) bool {
	if v == "" {
		return false
	}
	for _, r := range v {
		if (r < '0' || r > '9') && r != '.' {
			return false
		}
	}
	return !strings.HasPrefix(v, ".") && !strings.HasSuffix(v, ".") && !strings.Contains(v, "..")
}

// ---------------------------------------------------------------------------
// Commands

func runPreview(args []string) error {
	fs := newFlags("preview")
	dir := fs.String("dir", "changelog.d", "fragment directory")
	tag := fs.String("tag", "X.Y.Z", "version for the preview heading")
	date := fs.String("date", "YYYY-MM-DD", "date for the preview heading")
	if err := fs.Parse(args); err != nil {
		return err
	}
	fragments, err := readFragments(*dir)
	if err != nil {
		return err
	}
	fmt.Print(renderSection(*tag, *date, fragments))
	return nil
}

func runPromote(args []string) error {
	fs := newFlags("promote")
	dir := fs.String("dir", "changelog.d", "fragment directory")
	changelog := fs.String("changelog", "CHANGELOG.md", "changelog file")
	tag := fs.String("tag", "", "release tag, vX.Y.Z (required)")
	date := fs.String("date", "", "release date, YYYY-MM-DD (default: today UTC)")
	write := fs.Bool("write", true, "write CHANGELOG.md and remove the fragments")
	if err := fs.Parse(args); err != nil {
		return err
	}
	if !tagPattern.MatchString(*tag) {
		return fmt.Errorf("-tag must be vX.Y.Z, got %q", *tag)
	}
	version := strings.TrimPrefix(*tag, "v")
	if *date == "" {
		*date = time.Now().UTC().Format("2006-01-02")
	}
	fragments, err := readFragments(*dir)
	if err != nil {
		return err
	}
	data, err := os.ReadFile(*changelog)
	if err != nil {
		return err
	}
	if strings.Contains(string(data), releaseHeading(version)+"\n") {
		fmt.Printf("changelog: %s already has a %s section; nothing to do\n", *changelog, version)
		return nil
	}
	if len(fragments) == 0 {
		fmt.Printf("changelog: no fragments in %s; nothing to promote\n", *dir)
		return nil
	}
	out, err := promoteInto(string(data), version, *date, fragments)
	if err != nil {
		return err
	}
	if out == string(data) {
		fmt.Println("changelog: nothing to promote")
		return nil
	}
	if !*write {
		fmt.Print(out)
		return nil
	}
	if err := os.WriteFile(*changelog, []byte(out), 0o644); err != nil {
		return err
	}
	entries, err := os.ReadDir(*dir)
	if err != nil {
		return err
	}
	removed := 0
	for _, entry := range entries {
		if entry.Name() == "README.md" || entry.IsDir() {
			continue
		}
		if err := os.Remove(filepath.Join(*dir, entry.Name())); err != nil {
			return err
		}
		removed++
	}
	fmt.Printf("changelog: promoted %s into %s (%d fragment(s) removed)\n", version, *changelog, removed)
	return nil
}

func runCheck(args []string) error {
	fs := newFlags("check")
	dir := fs.String("dir", "changelog.d", "fragment directory")
	changelog := fs.String("changelog", "CHANGELOG.md", "changelog file")
	baseRef := fs.String("base-ref", "origin/main", "git ref the PR is compared against")
	if err := fs.Parse(args); err != nil {
		return err
	}
	fragments, err := readFragments(*dir)
	if err != nil {
		return err
	}
	fmt.Printf("changelog: %d fragment(s) in %s are well formed\n", len(fragments), *dir)

	labels := map[string]bool{}
	for _, raw := range []string{os.Getenv("PR_LABELS"), os.Getenv("CHANGELOG_LABELS")} {
		if raw == "" {
			continue
		}
		var list []string
		if err := json.Unmarshal([]byte(raw), &list); err != nil {
			return fmt.Errorf("PR_LABELS is not a JSON array of strings: %w", err)
		}
		for _, l := range list {
			labels[l] = true
		}
	}
	optOut := labels["no-changelog"]
	author := os.Getenv("PR_AUTHOR")
	bot := author == "dependabot[bot]" || author == "app/dependabot" || author == "dependabot"

	changed, err := gitOutput("diff", "--name-only", *baseRef+"...HEAD")
	if err != nil {
		return err
	}
	changed = strings.TrimSpace(changed)
	files := []string{}
	if changed != "" {
		files = strings.Split(changed, "\n")
	}
	addedOrModified := map[string]bool{}
	if out, err := gitOutput("diff", "--name-only", "--diff-filter=AM", *baseRef+"...HEAD"); err == nil {
		for _, f := range strings.Split(strings.TrimSpace(out), "\n") {
			addedOrModified[f] = true
		}
	}

	var requiredBy []string
	for _, f := range files {
		if requiresNote(f) {
			requiredBy = append(requiredBy, f)
		}
	}
	addedNote := false
	for f := range addedOrModified {
		if strings.HasPrefix(f, "changelog.d/") && f != "changelog.d/README.md" {
			addedNote = true
		}
	}
	if len(requiredBy) > 0 && !addedNote && !optOut && !bot {
		return fmt.Errorf("this PR needs a release note because it changes %s. Add a new file under changelog.d/ (see changelog.d/README.md), or add the %q label when the change is not user-visible", strings.Join(requiredBy, ", "), "no-changelog")
	}

	baseContent, err := gitOutput("show", *baseRef+":"+*changelog)
	if err != nil {
		return fmt.Errorf("cannot read %s at %s: %w", *changelog, *baseRef, err)
	}
	headContent, err := os.ReadFile(*changelog)
	if err != nil {
		return err
	}
	baseLines := strings.Split(baseContent, "\n")
	bh, err := unreleasedIndex(baseLines)
	if err != nil {
		return fmt.Errorf("%s at %s: %w", *changelog, *baseRef, err)
	}
	bn := nextReleaseIndex(baseLines, bh)
	headLines := strings.Split(string(headContent), "\n")
	hh, err := unreleasedIndex(headLines)
	if err != nil {
		return err
	}
	hn := nextReleaseIndex(headLines, hh)
	if added := addedEntries(legacyEntries(baseLines, bh, bn), legacyEntries(headLines, hh, hn)); len(added) > 0 {
		return fmt.Errorf("CHANGELOG.md has %d new line(s) under [Unreleased] (first: %q); entries go in changelog.d/ (see changelog.d/README.md), and only the release promotion writes that section", len(added), added[0])
	}
	suffix := ""
	if optOut {
		suffix = ", no-changelog label set"
	}
	fmt.Println("changelog: OK (no direct edit of [Unreleased]" + suffix + ")")
	return nil
}

func requiresNote(path string) bool {
	lower := strings.ToLower(path)
	if strings.HasSuffix(lower, ".md") {
		return false
	}
	if path == "go.mod" || path == "go.sum" || path == "scripts/bind.sh" {
		return true
	}
	if testDir.MatchString(path) {
		return false
	}
	base := filepath.Base(path)
	for _, suffix := range []string{"Tests.swift", "Test.swift", "Test.kt", "Tests.kt", "Test.java"} {
		if strings.HasSuffix(base, suffix) {
			return false
		}
	}
	for _, prefix := range []string{"ios/", "macos/", "android/", "mobile-shared/"} {
		if strings.HasPrefix(path, prefix) {
			return true
		}
	}
	return false
}

func gitOutput(args ...string) (string, error) {
	cmd := exec.Command("git", args...)
	out, err := cmd.Output()
	if err != nil {
		var exit *exec.ExitError
		if errors.As(err, &exit) {
			return "", fmt.Errorf("git %s: %s", strings.Join(args, " "), strings.TrimSpace(string(exit.Stderr)))
		}
		return "", err
	}
	return string(out), nil
}
