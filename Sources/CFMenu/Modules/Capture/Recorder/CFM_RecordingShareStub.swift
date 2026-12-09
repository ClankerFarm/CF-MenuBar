// SPDX-License-Identifier: PolyForm-Strict-1.0.0
// Copyright (c) 2026 ClankerFarm

import Foundation

enum RecordingShareDuration: Int, CaseIterable, Identifiable {
    case oneHour = 3600
    case sixHours = 21600
    var id: Int { rawValue }
    func title(_ strings: ScreenshotFeatureStrings) -> String { "" }
}

struct RecordingShareRecord: Identifiable, Codable, Equatable {
    let id: String
    let url: URL
    let deleteToken: String
    let createdAt: Date
    let expiresAt: Date
}

enum RecordingSharingSupport {
    static let maximumUploadBytes = 0
    struct EncodingPlan {
        let size: CGSize
        let frameRate: Int
        let videoBitRate: Int
        let audioBitRate: Int?
    }
    static func encodingPlan(duration: Double, baseSize: CGSize, sourceFrameRate: Int,
                             hasAudio: Bool, bitRateScale: Double) -> EncodingPlan? { nil }
    static func retryScale(current: Double, actualBytes: Int) -> Double? { nil }
}

enum RecordingShareError: Error {
    case disabled
}

final class RecordingShareService: ObservableObject {
    static let shared = RecordingShareService()
    @Published private(set) var records: [RecordingShareRecord] = []
    private init() {}
    func createLink(artifact: RecorderExporter.ShareArtifact, duration: RecordingShareDuration) async throws -> RecordingShareRecord {
        artifact.discard()
        throw RecordingShareError.disabled
    }
    func delete(_ record: RecordingShareRecord) async throws {}
    func copy(_ url: URL) -> Bool { false }
    func refresh() {}
}
