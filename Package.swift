// swift-tools-version:5.9
// SPDX-License-Identifier: PolyForm-Strict-1.0.0
// Copyright (c) 2026 ClankerFarm

import PackageDescription

let package = Package(
    name: "CF-Menu",
    platforms: [.macOS(.v14)],
    targets: [
        .systemLibrary(
            name: "AudioTap",
            path: "Sources/CFMenuSystemShims/AudioTap"
        ),
        .systemLibrary(
            name: "HIDEvent",
            path: "Sources/CFMenuSystemShims/HIDEvent"
        ),
        .systemLibrary(
            name: "VMStats",
            path: "Sources/CFMenuSystemShims/VMStats"
        ),
        .target(
            name: "CFMenuGIFCodec",
            path: "Sources/CFMenuGIFCodec",
            sources: ["RecorderGIFCodec.c", "vendor/cgif/cgif_raw.c"]
        ),
        .executableTarget(
            name: "CFMenu",
            dependencies: ["VMStats", "HIDEvent", "AudioTap", "CFMenuGIFCodec"],
            path: "Sources/CFMenu"
        )
    ]
)
