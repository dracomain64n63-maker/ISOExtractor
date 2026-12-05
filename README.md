# Xbox ISO Extractor

A native SwiftUI iOS app for cataloguing Xbox disc images and Games on Demand packages, browsing XDVDFS contents, extracting files, and exporting an XISO game partition.

## App features in this build

- Xbox-inspired dark interface with Library, Extract, Convert, and Settings tabs.
- Import multiple `.iso` and `.xiso` files.
- Import Xbox 360 Games on Demand packages by selecting a folder containing the package header and matching `.data` folder.
- Detect raw XISO and common XGD1, XGD2, and XGD3 game-partition layouts.
- Read XDVDFS directory trees and display folder/file paths, sizes, and metadata.
- Read XEX2 execution metadata when present, including Title ID and version.
- Extract the complete XDVDFS filesystem.
- Extract the directory containing `default.xex` as the game-files mode; if `default.xex` is at the root or cannot be used to isolate a folder, the app safely falls back to full extraction.
- Select individual files and folders for extraction.
- Stream file data in 1 MiB chunks rather than loading entire disc images into memory.
- Export a trimmed XISO game-partition image from supported ISO/XISO or Games on Demand sources.
- Save the imported library index and source files in the app's own storage.
- Export extracted folders and XISO files through the iOS Files interface.
- Offline operation; no telemetry, online artwork lookup, or game execution.

## Current format boundaries

This is a first implementation, not a claim of universal Xbox image compatibility. The parser probes the raw XISO layout and common XGD1/XGD2/XGD3 partition offsets. Real-world mastering variations still need validation against a broad set of user-owned sample images.

Games on Demand support in this build is **read and extract**. It reads the package header and the associated `*.data/DataNNNN` stream and exposes the contained XDVDFS filesystem. It does not create or rebuild GoD/STFS packages.

The following XGDTool formats and authoring/conversion paths are not implemented in this dependency-free Swift build:

- CCI, CSO, and ZAR container decoding.
- ISO-to-GoD authoring or GoD package rebuilding.
- Extracted-folder-to-XISO authoring.
- Online title databases and downloaded cover art.

The Convert tab only offers the XISO partition export that is implemented and validated by the included synthetic tests. The app does not emulate, launch, patch, or run Xbox games.

## Build with GitHub Actions

1. Upload the contents of this project folder to the root of your GitHub repository.
2. Separately create `.github/workflows/build.yml` and paste in the workflow supplied with this project.
3. Open **Actions** and run **Build Xbox ISO Extractor IPA**.
4. Download the `XboxISOExtractor-IPA` artifact from the completed workflow run.

The workflow uses a GitHub-hosted macOS/Xcode runner. The application itself uses only Apple system frameworks; there are no Swift Package Manager packages, CocoaPods, Carthage, XcodeGen, or external extraction executables.

## Local parser tests

On a machine with Swift installed, run:

```bash
bash Tests/run-core-tests.sh
```

The smoke tests construct synthetic images locally and verify raw XISO parsing, nested directory traversal, XEX metadata parsing, full extraction, game-files extraction, XISO export/re-import, the GoD virtual-stream mapping across a subpart hash gap, and malformed-image rejection. These synthetic tests do not replace testing against real Xbox disc images and real GoD packages.

## Project

- Xcode project: `XboxISOExtractor.xcodeproj`
- Shared scheme: `XboxISOExtractor`
- iOS deployment target: 17.0
- Bundle identifier: `com.squirtletugs.xboxisoextractor`
- Source language: Swift / SwiftUI
