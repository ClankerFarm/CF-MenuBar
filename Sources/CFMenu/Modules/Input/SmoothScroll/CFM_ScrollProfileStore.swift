// SPDX-License-Identifier: PolyForm-Strict-1.0.0
// Copyright (c) 2026 ClankerFarm

import AppKit
import Foundation

enum ScrollModifierKey: String, Codable, CaseIterable, Identifiable {
    case none
    case option
    case shift
    case control
    case command

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: return "None"
        case .option: return "Option (\u{2325})"
        case .shift: return "Shift (\u{21E7})"
        case .control: return "Control (\u{2303})"
        case .command: return "Command (\u{2318})"
        }
    }

    var flagMask: CGEventFlags? {
        switch self {
        case .none: return nil
        case .option: return .maskAlternate
        case .shift: return .maskShift
        case .control: return .maskControl
        case .command: return .maskCommand
        }
    }

    func isPressed(in flags: CGEventFlags) -> Bool {
        guard let mask = flagMask else { return false }
        return flags.contains(mask)
    }
}

struct ScrollProfile: Codable, Equatable {
    var smoothVertical: Bool
    var smoothHorizontal: Bool
    var reverseVertical: Bool
    var reverseHorizontal: Bool
    var step: Double
    var speed: Double
    var duration: Double
    var dashKey: ScrollModifierKey
    var toggleKey: ScrollModifierKey
    var blockKey: ScrollModifierKey
    var dashAmplification: Double
    var simulateTrackpad: Bool

    static let `default` = ScrollProfile(
        smoothVertical: true,
        smoothHorizontal: false,
        reverseVertical: false,
        reverseHorizontal: false,
        step: 33.6,
        speed: 2.70,
        duration: 4.35,
        dashKey: .shift,
        toggleKey: .option,
        blockKey: .control,
        dashAmplification: 5.0,
        simulateTrackpad: false
    )
}

struct ScrollAppRule: Codable, Equatable, Identifiable {
    var id: String { path }
    let path: String
    var displayName: String
    var inherit: Bool
    var profile: ScrollProfile
}

final class ScrollProfileStore: ObservableObject {
    static let shared = ScrollProfileStore()

    @Published var globalProfile: ScrollProfile {
        didSet {
            saveGlobalProfile()
            syncSnapshot()
        }
    }

    @Published var appRules: [ScrollAppRule] {
        didSet {
            saveAppRules()
            syncSnapshot()
        }
    }

    @Published var allowlistMode: Bool {
        didSet {
            UserDefaults.standard.set(allowlistMode, forKey: DefaultsKey.smoothScrollAllowlistMode)
            syncSnapshot()
        }
    }

    @Published var normalizeTiming: Bool {
        didSet {
            UserDefaults.standard.set(normalizeTiming, forKey: DefaultsKey.smoothScrollNormalizeTiming)
            syncSnapshot()
            onNormalizeTimingChanged?(normalizeTiming)
        }
    }

    var onNormalizeTimingChanged: ((Bool) -> Void)?

    private let snapshotLock = NSLock()
    private var cachedGlobal: ScrollProfile
    private var cachedAllowlistMode: Bool
    private var cachedRulesByPath: [String: ScrollAppRule] = [:]

    private init() {
        let loadedGlobal = Self.loadGlobalProfile()
        let loadedRules = Self.loadAppRules()
        let loadedAllowlist = UserDefaults.standard.bool(forKey: DefaultsKey.smoothScrollAllowlistMode)
        let loadedNormalize = UserDefaults.standard.bool(forKey: DefaultsKey.smoothScrollNormalizeTiming)

        self.globalProfile = loadedGlobal
        self.appRules = loadedRules
        self.allowlistMode = loadedAllowlist
        self.normalizeTiming = loadedNormalize

        self.cachedGlobal = loadedGlobal
        self.cachedAllowlistMode = loadedAllowlist
        self.cachedRulesByPath = Dictionary(uniqueKeysWithValues: loadedRules.map { ($0.path, $0) })
    }

    func resetGlobalDefaults() {
        globalProfile = .default
        allowlistMode = false
        normalizeTiming = false
    }

    func addApplication(url: URL) {
        let resolvedPath = url.standardizedFileURL.path
        if appRules.contains(where: { $0.path == resolvedPath }) {
            return
        }
        let bundleName = Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? url.deletingPathExtension().lastPathComponent
        let rule = ScrollAppRule(
            path: resolvedPath,
            displayName: bundleName,
            inherit: true,
            profile: globalProfile
        )
        appRules.append(rule)
    }

    func removeApplication(path: String) {
        appRules.removeAll { $0.path == path }
    }

    func updateRule(_ updated: ScrollAppRule) {
        guard let idx = appRules.firstIndex(where: { $0.path == updated.path }) else { return }
        appRules[idx] = updated
    }

    func resolveProfile(bundlePath: String?, executablePath: String?) -> ScrollProfile {
        resolveEffectiveProfile(bundlePath: bundlePath, executablePath: executablePath).profile
    }

    func resolveEffectiveProfile(bundlePath: String?, executablePath: String?) -> (profile: ScrollProfile, isCustom: Bool) {
        snapshotLock.lock()
        let global = cachedGlobal
        let allowlist = cachedAllowlistMode
        let rule = (bundlePath.flatMap { cachedRulesByPath[$0] })
            ?? (executablePath.flatMap { cachedRulesByPath[$0] })
        snapshotLock.unlock()

        if let rule {
            if !rule.inherit {
                return (rule.profile, true)
            }
            if allowlist {
                return (global, false)
            }
            var disabled = global
            disabled.smoothVertical = false
            disabled.smoothHorizontal = false
            return (disabled, false)
        }

        if allowlist {
            var disabled = global
            disabled.smoothVertical = false
            disabled.smoothHorizontal = false
            return (disabled, false)
        }
        return (global, false)
    }

    private func syncSnapshot() {
        snapshotLock.lock()
        cachedGlobal = globalProfile
        cachedAllowlistMode = allowlistMode
        cachedRulesByPath = Dictionary(uniqueKeysWithValues: appRules.map { ($0.path, $0) })
        snapshotLock.unlock()
    }

    private func saveGlobalProfile() {
        if let data = try? JSONEncoder().encode(globalProfile) {
            UserDefaults.standard.set(data, forKey: DefaultsKey.smoothScrollProfileJSON)
        }
    }

    private func saveAppRules() {
        if let data = try? JSONEncoder().encode(appRules) {
            UserDefaults.standard.set(data, forKey: DefaultsKey.smoothScrollAppRulesJSON)
        }
    }

    private static func loadGlobalProfile() -> ScrollProfile {
        guard let data = UserDefaults.standard.data(forKey: DefaultsKey.smoothScrollProfileJSON),
              let decoded = try? JSONDecoder().decode(ScrollProfile.self, from: data) else {
            return .default
        }
        return decoded
    }

    private static func loadAppRules() -> [ScrollAppRule] {
        guard let data = UserDefaults.standard.data(forKey: DefaultsKey.smoothScrollAppRulesJSON),
              let decoded = try? JSONDecoder().decode([ScrollAppRule].self, from: data) else {
            return []
        }
        return decoded
    }
}
