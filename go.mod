// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

// This repo is its own Go module, depending on ferret-scan as an ORDINARY
// versioned dependency. The facade in mobile-shared/ imports only the engine's
// PUBLIC pkg/scan, so `gomobile bind` runs directly here — there is no longer a
// checkout of the engine to inject our source into (see SPEC §8).
module github.com/awslabs/ferret-scan-mobile

go 1.27

require github.com/awslabs/ferret-scan/v2 v2.8.0

// The gomobile/gobind CLIs generate the shipped XCFramework, and CI pins them to
// the SAME x/mobile version this module requires (tests-apple.yml reads it via
// `go list -m`). Nothing in the module's own packages imports x/mobile, so a bare
// `go mod tidy` used to DROP the requirement — which is exactly what dependabot's
// updater did while bumping the engine, breaking every Apple CI lane at the
// "Install gomobile" step. The tool directive makes the requirement load-bearing
// to tidy itself, so no tidy — human or bot — can remove it again.
tool golang.org/x/mobile/cmd/gomobile

require (
	github.com/clipperhouse/uax29/v2 v2.7.0 // indirect
	github.com/fatih/color v1.19.0 // indirect
	github.com/hhrutter/tiff v1.0.8 // indirect
	github.com/ledongthuc/pdf v0.0.0-20250511090121-5959a4027728 // indirect
	github.com/mattn/go-colorable v0.1.16 // indirect
	github.com/mattn/go-isatty v0.0.24 // indirect
	github.com/mattn/go-runewidth v0.0.31 // indirect
	github.com/pdfcpu/pdfcpu v0.16.4 // indirect
	github.com/richardlehane/mscfb v1.0.10 // indirect
	github.com/richardlehane/msoleps v1.0.6 // indirect
	github.com/rwcarlsen/goexif v0.0.0-20190401172101-9e8deecbddbd // indirect
	github.com/xdg-go/stringprep v1.0.5 // indirect
	go.yaml.in/yaml/v3 v3.0.6 // indirect
	golang.org/x/crypto v0.59.0 // indirect
	golang.org/x/image v0.48.0 // indirect
	golang.org/x/mobile v0.0.0-20260709172247-6129f5bee9d5 // indirect
	golang.org/x/mod v0.42.0 // indirect
	golang.org/x/sync v0.25.0 // indirect
	golang.org/x/sys v0.50.0 // indirect
	golang.org/x/text v0.44.0 // indirect
	golang.org/x/tools v0.52.0 // indirect
	gopkg.in/yaml.v3 v3.0.1 // indirect
)
