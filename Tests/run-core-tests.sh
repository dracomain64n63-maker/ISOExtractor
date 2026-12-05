#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${TMPDIR:-/tmp}/xbox-iso-extractor-tests"
mkdir -p "$BUILD_DIR"

swiftc \
  "$ROOT/XboxISOExtractor/Models/XboxModels.swift" \
  "$ROOT/XboxISOExtractor/Services/DiscImageReaders.swift" \
  "$ROOT/XboxISOExtractor/Services/XDVDFSParser.swift" \
  "$ROOT/XboxISOExtractor/Services/XEXMetadataParser.swift" \
  "$ROOT/XboxISOExtractor/Services/ExtractionService.swift" \
  "$ROOT/Tests/CoreParserSmokeTests.swift" \
  -o "$BUILD_DIR/CoreParserSmokeTests"

"$BUILD_DIR/CoreParserSmokeTests"
