// SPDX-License-Identifier: PolyForm-Strict-1.0.0
// Copyright (c) 2026 ClankerFarm

import Foundation

enum ScreenshotShareDuration: Int, CaseIterable, Identifiable {
    case oneHour = 3600
    case sixHours = 21600
    case twentyFourHours = 86400
    var id: Int { rawValue }
    static func saved(in defaults: UserDefaults = .standard) -> ScreenshotShareDuration { .oneHour }
    func title(_ strings: ScreenshotFeatureStrings) -> String { "" }
}

struct ScreenshotShareRecord: Identifiable, Codable, Equatable {
    let id: String
    let url: URL
    let deleteToken: String
    let createdAt: Date
    let expiresAt: Date
}

enum ScreenshotSharingSupport {
    static func uploadShortcutEnabled(in defaults: UserDefaults = .standard) -> Bool { false }
    static func retainsLatestCapture(in defaults: UserDefaults = .standard) -> Bool { false }
    static func copyLink(_ record: ScreenshotShareRecord, using copy: (URL) -> Bool, dismiss: () -> Void) -> Bool { false }
}

struct ScreenshotLinkCopyRetry {
    func record(for captureID: UUID, availableRecords: [ScreenshotShareRecord]) -> ScreenshotShareRecord? { nil }
    mutating func remember(_ record: ScreenshotShareRecord, for captureID: UUID) {}
    mutating func clear() {}
}

enum ScreenshotShareError: Error {
    case disabled
}

final class ScreenshotShareService: ObservableObject {
    static let shared = ScreenshotShareService()
    @Published private(set) var records: [ScreenshotShareRecord] = []
    private init() {}
    func createLink(pngData: Data, duration: ScreenshotShareDuration) async throws -> ScreenshotShareRecord {
        throw ScreenshotShareError.disabled
    }
    func delete(_ record: ScreenshotShareRecord) async throws {}
    func copy(_ url: URL) -> Bool { false }
    func refresh() {}
}
