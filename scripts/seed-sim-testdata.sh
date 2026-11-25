#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
#
# Load persistent test data into the BOOTED iOS Simulator so you can always test
# a scan without re-seeding:
#   • sample FILES  -> the app's Documents/FerretTestFiles (browsable via the
#     folder picker: "On My iPhone" > Ferret Scan > FerretTestFiles).
#   • sample IMAGES -> the Simulator's photo library (for the Photo Scan flow).
#
# All values are AWS-reserved DOCUMENTATION examples (e.g. AKIAIOSFODNN7EXAMPLE)
# or obvious test values (4111 1111 1111 1111) — NOT real secrets. They exist so
# the scanner has something to detect.
#
# Usage:
#   ./scripts/seed-sim-testdata.sh          # files + images into the booted sim
#   ./scripts/seed-sim-testdata.sh files    # only the files
#   ./scripts/seed-sim-testdata.sh images   # only the photo-library images
#
# Prereqs: the app must be installed on the booted sim (run `make -f Makefile.ios
# run` first) for the Documents container to exist.

set -euo pipefail
BUNDLE_ID="com.awslabs.ferretscan.app"
WHAT="${1:-all}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

seed_files() {
  local container docs
  # Resolve the container on its own line so a failure is caught. Appending to
  # the substitution in one string hid xcrun's exit status: with no booted
  # simulator or app installed, docs became /Documents/FerretTestFiles and
  # mkdir -p ran against the filesystem root.
  if ! container="$(xcrun simctl get_app_container booted "$BUNDLE_ID" data 2>/dev/null)" \
     || [ -z "$container" ] || [ ! -d "$container" ]; then
    echo "error: no data container for $BUNDLE_ID on a booted simulator." >&2
    echo "       Boot a simulator and install the app (xcodebuild ... run) first." >&2
    exit 1
  fi
  docs="$container/Documents/FerretTestFiles"
  mkdir -p "$docs"

  cat > "$docs/contacts.csv" <<'EOF'
name,email,phone,ssn,card
Jordan Lee,jordan@example.com,206-555-0123,612-20-6832,5500 0000 0000 0004
Ashley Borden,ashley@example.com,(415) 555-0199,457-55-5462,4111 1111 1111 1111
Sam Rivers,sam.rivers@example.org,+1-212-555-0147,078-05-1120,3782 822463 10005
EOF
  cat > "$docs/employee-record.txt" <<'EOF'
Employee: Brian Hileman
DOB: 1984-07-19
SSN: 612-20-6833
Home: 1600 Amphitheatre Parkway, Mountain View, CA 94043
Driver's License (CA): I1234562
Medicare (MBI): 1EG4-TE5-MK73
EOF
  cat > "$docs/secrets.json" <<'EOF'
{
  "awsAccessKeyId": "AKIAIOSFODNN7EXAMPLE",
  "awsSecretAccessKey": "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
  "dbPassword": "hunter2",
  "otpauth": "otpauth://totp/ACME:alice@example.com?secret=JBSWY3DPEHPK3PXP&issuer=ACME"
}
EOF
  cat > "$docs/invoice.md" <<'EOF'
# Invoice 2026-0042
Bill to: Ashley Borden
IBAN: DE89 3704 0044 0532 0130 00
SWIFT/BIC: COBADEFFXXX
Routing: 021000021  Account: 000123456789
Amount due: $4,200.00
EOF
  cat > "$docs/notes.txt" <<'EOF'
Call our demo line at 555-0100 for testing.
Test card (do not charge): 4111 1111 1111 1111
Reminder: rotate the AKIAIOSFODNN7EXAMPLE key.
EOF
  cat > "$docs/clean.txt" <<'EOF'
Meeting notes: ship the release, update the changelog, thank the team.
Nothing sensitive here.
EOF

  # A file the scanner CANNOT read, for testing the partial-scan caveat. It is a
  # real zip (so the .docx extractor opens it) with no word/document.xml (so the
  # extraction yields nothing), and its payload is DEFLATED so the SSN inside is
  # not visible to the raw-text fallback either.
  #
  # That combination is the point: the scan comes back findingCount 0, error EMPTY,
  # incomplete TRUE — a file that demonstrably contains an SSN, reported with zero
  # findings. It is the only shape where nothing but the `incomplete` flag stands
  # between the user and a green "No sensitive data detected" badge, so it is what
  # you scan to check that the amber banner appears, that it names a reason, and
  # that the green badge does NOT.
  #
  # Plain text in a .docx does NOT work for this: the engine's raw-text fallback
  # still finds the SSN, so you get a finding instead of the clean-looking case.
  local partial="$WORK/partial"
  mkdir -p "$partial"
  # Path passed as an argument, never spliced into the Python source: a quote
  # in $TMPDIR would otherwise break (or inject into) the program.
  python3 -c 'import sys; open(sys.argv[1], "w").write("SSN 449-87-4100 " + "padding " * 200)' \
    "$partial/notes.txt"
  (cd "$partial" && zip -9 -q unreadable-payroll.docx notes.txt)
  cp "$partial/unreadable-payroll.docx" "$docs/"

  echo "✅ files -> $docs"
  echo "   In the app: Scan a Folder > On My iPhone > Ferret Scan > FerretTestFiles"
  echo "   unreadable-payroll.docx should show the AMBER 'did not fully complete'"
  echo "   banner with a reason, and NO green 'No sensitive data detected' badge."
}

seed_images() {
  local out="$WORK/images"; mkdir -p "$out"
  cat > "$WORK/genimg.swift" <<'SWIFT'
import AppKit
let out = CommandLine.arguments[1]
func makeImage(_ name: String, _ lines: [String]) {
    let w = 900, h = 560
    let img = NSImage(size: NSSize(width: w, height: h)); img.lockFocus()
    NSColor.white.setFill(); NSRect(x: 0, y: 0, width: w, height: h).fill()
    let para = NSMutableParagraphStyle(); para.lineSpacing = 10
    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedSystemFont(ofSize: 30, weight: .regular),
        .foregroundColor: NSColor.black, .paragraphStyle: para]
    (lines.joined(separator: "\n") as NSString)
        .draw(in: NSRect(x: 40, y: 40, width: w - 80, height: h - 80), withAttributes: attrs)
    img.unlockFocus()
    guard let t = img.tiffRepresentation, let r = NSBitmapImageRep(data: t),
          let png = r.representation(using: .png, properties: [:]) else { return }
    try? png.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
}
makeImage("id-card", ["STATE OF CALIFORNIA", "DRIVER LICENSE", "DL  I1234562",
    "Ashley Borden", "DOB 07/19/1984", "SSN 612-20-6834"])
makeImage("receipt", ["COFFEE HOUSE — RECEIPT", "VISA  4111 1111 1111 1111",
    "Exp 08/29   Auth 001234", "Total: $18.40"])
makeImage("screenshot-creds", ["Welcome back!", "email: jordan@example.com",
    "temp password: hunter2", "AWS key: AKIAIOSFODNN7EXAMPLE"])
makeImage("clean-photo", ["SUNSET TRAIL", "2.4 miles — moderate",
    "Trailhead opens 6am", "Bring water"])
SWIFT
  swift "$WORK/genimg.swift" "$out"
  xcrun simctl addmedia booted "$out"/*.png
  echo "✅ images -> booted sim photo library (4 images)"
  echo "   In the app: Scan Photos > pick id-card / receipt / screenshot-creds"
}

case "$WHAT" in
  files)  seed_files ;;
  images) seed_images ;;
  all)    seed_files; seed_images ;;
  *) echo "usage: $0 [files|images|all]" >&2; exit 2 ;;
esac
echo "Done."
