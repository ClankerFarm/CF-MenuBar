// SPDX-License-Identifier: PolyForm-Strict-1.0.0
// Copyright (c) 2026 ClankerFarm

import Foundation

enum UninstallerAppRules {
    struct Rule {
        let includeTokens: [String]
        let excludeTokens: [String]
    }

    static let sdkCacheSubdirectories: [String] = [
        "WebKit",
        "Google",
        "Mozilla",
        "com.apple.helpd",
        "com.apple.bird",
        "CloudKit",
    ]

    private static let exactRules: [String: Rule] = [
        "com.microsoft.vscode": Rule(
            includeTokens: ["vscode", ".vscode", "com.microsoft.vscode"],
            excludeTokens: []
        ),
        "company.thebrowser.browser": Rule(
            includeTokens: ["arc"],
            excludeTokens: ["archive", "arch", "arcade"]
        ),
        "com.google.chrome": Rule(
            includeTokens: ["google", "chrome"],
            excludeTokens: ["chromedriver"]
        ),
        "com.microsoft.edgemac": Rule(
            includeTokens: ["microsoft edge", "msedge"],
            excludeTokens: []
        ),
        "org.mozilla.firefox": Rule(
            includeTokens: ["mozilla", "firefox"],
            excludeTokens: []
        ),
        "org.mozilla.thunderbird": Rule(
            includeTokens: ["thunderbird"],
            excludeTokens: []
        ),
        "com.logi.optionsplus": Rule(
            includeTokens: ["logioptionsplus", "logitech"],
            excludeTokens: []
        ),
        "com.microsoft.teams2": Rule(
            includeTokens: ["teams", "msteams"],
            excludeTokens: []
        ),
        "com.microsoft.teams": Rule(
            includeTokens: ["teams", "msteams"],
            excludeTokens: []
        ),
        "com.apple.dt.xcode": Rule(
            includeTokens: ["xcode", "developer"],
            excludeTokens: ["simulator"]
        ),
        "com.robotsandpencils.xcodesapp": Rule(
            includeTokens: ["xcodes", "xcode"],
            excludeTokens: []
        ),
        "com.1password.1password": Rule(
            includeTokens: ["1password"],
            excludeTokens: []
        ),
        "com.native-instruments.nativeaccess": Rule(
            includeTokens: ["native instruments", "native access"],
            excludeTokens: []
        ),
    ]

    private static let prefixRules: [(prefix: String, rule: Rule)] = [
        ("com.jetbrains.", Rule(includeTokens: ["jetbrains"], excludeTokens: [])),
    ]

    static func rule(forBundleIDs bundleIDs: Set<String>) -> Rule? {
        var includes: [String] = []
        var excludes: [String] = []
        for rawID in bundleIDs {
            let id = rawID.lowercased()
            if let exact = exactRules[id] {
                includes.append(contentsOf: exact.includeTokens)
                excludes.append(contentsOf: exact.excludeTokens)
            }
            for entry in prefixRules where id.hasPrefix(entry.prefix) {
                includes.append(contentsOf: entry.rule.includeTokens)
                excludes.append(contentsOf: entry.rule.excludeTokens)
            }
        }
        guard !includes.isEmpty else { return nil }
        return Rule(includeTokens: includes, excludeTokens: excludes)
    }

    static func activeIncludeTokens(forInstalledBundleIDs installedIDs: Set<String>) -> Set<String> {
        var tokens = Set<String>()
        for rawID in installedIDs {
            let id = rawID.lowercased()
            if let exact = exactRules[id] {
                tokens.formUnion(exact.includeTokens)
            }
            for entry in prefixRules where id.hasPrefix(entry.prefix) {
                tokens.formUnion(entry.rule.includeTokens)
            }
        }
        return tokens
    }

    private static let helperSuffixes = [
        ".helper",
        ".agent",
        ".daemon",
        ".launcher",
        ".loginitem",
        ".extension",
        ".updater",
        ".xpc",
        ".electron",
    ]

    static func baseBundleIdentifiers(from bundleID: String) -> [String] {
        var results: [String] = []
        var current = bundleID
        for suffix in helperSuffixes where current.lowercased().hasSuffix(suffix) {
            let stripped = String(current.dropLast(suffix.count))
            if stripped.split(separator: ".").count >= 2 {
                results.append(stripped)
                current = stripped
            }
        }
        return results
    }

    static func executableBinaryTokens(in appURL: URL) -> [String] {
        let macOSDir = appURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: macOSDir,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        var tokens: [String] = []
        for entry in entries {
            let values = try? entry.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values?.isSymbolicLink != true, values?.isRegularFile == true else { continue }
            let rawName = entry.lastPathComponent
            let normalized = UninstallerSupport.normalizedToken(rawName)
            if normalized.count >= 5 {
                tokens.append(normalized)
            }
        }
        return tokens
    }

    static func isSteamWrapper(at appURL: URL) -> Bool {
        let runScript = appURL.appendingPathComponent("Contents/MacOS/run.sh")
        guard let data = try? Data(contentsOf: runScript),
              data.count <= 32_768,
              let contents = String(data: data, encoding: .utf8) else {
            return false
        }
        return contents.contains("steam://rungameid")
    }
}
