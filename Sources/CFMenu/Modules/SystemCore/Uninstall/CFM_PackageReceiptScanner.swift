// SPDX-License-Identifier: PolyForm-Strict-1.0.0
// Copyright (c) 2026 ClankerFarm

import Darwin
import Foundation

enum PackageReceiptScanner {
    static func matchingPackageIDs(forBundleIDs bundleIDs: Set<String>) -> [String] {
        guard !bundleIDs.isEmpty else { return [] }
        guard let output = runProcess("/usr/sbin/pkgutil", arguments: ["--pkgs"]) else {
            return []
        }
        let lowerTargets = Set(bundleIDs.map { $0.lowercased() })
        return output
            .split(whereSeparator: \.isNewline)
            .map(String.init)
            .filter { pkgID in
                let lowerPkg = pkgID.lowercased()
                return lowerTargets.contains { target in
                    lowerPkg == target || lowerPkg.hasPrefix(target + ".")
                }
            }
    }

    static func candidatePaths(forPackageIDs packageIDs: [String]) -> [URL] {
        guard !packageIDs.isEmpty else { return [] }
        let fm = FileManager.default
        let home = NSHomeDirectory()
        let allowedPrefixes = [
            "/Applications/",
            "/Library/",
            home + "/Library/",
            "/Users/Shared/",
        ]
        var urls: [URL] = []

        for pkgID in packageIDs {
            guard let infoOut = runProcess("/usr/sbin/pkgutil", arguments: ["--pkg-info", pkgID]),
                  let filesOut = runProcess("/usr/sbin/pkgutil", arguments: ["--files", pkgID]) else {
                continue
            }
            let location = parsePkgLocation(infoOut)
            let baseURL = URL(fileURLWithPath: location.isEmpty ? "/" : location, isDirectory: true)
            for relLine in filesOut.split(whereSeparator: \.isNewline) {
                let rel = String(relLine).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rel.isEmpty, !rel.contains("..") else { continue }
                let resolved = baseURL.appendingPathComponent(rel).standardizedFileURL
                let path = resolved.path
                guard allowedPrefixes.contains(where: { path.hasPrefix($0) }) else { continue }
                guard !UninstallerSupport.isSymbolicLink(resolved),
                      fm.fileExists(atPath: path) else { continue }
                urls.append(resolved)
            }
        }
        return urls
    }

    static func bootoutUserLaunchAgentIfNeeded(at plistURL: URL) {
        let userAgentsPrefix = NSHomeDirectory() + "/Library/LaunchAgents/"
        let path = plistURL.standardizedFileURL.path
        guard path.hasPrefix(userAgentsPrefix),
              plistURL.pathExtension.lowercased() == "plist",
              !UninstallerSupport.isSymbolicLink(plistURL) else {
            return
        }
        let domain = "gui/\(getuid())"
        _ = runProcess("/bin/launchctl", arguments: ["bootout", domain, path])
    }

    private static func parsePkgLocation(_ info: String) -> String {
        var volume = "/"
        var location = ""
        for line in info.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("volume:") {
                volume = trimmed.dropFirst("volume:".count).trimmingCharacters(in: .whitespaces)
            } else if trimmed.hasPrefix("location:") {
                location = trimmed.dropFirst("location:".count).trimmingCharacters(in: .whitespaces)
            }
        }
        let base = volume.isEmpty ? "/" : volume
        if location.isEmpty {
            return base
        }
        return URL(fileURLWithPath: base, isDirectory: true)
            .appendingPathComponent(location)
            .standardizedFileURL.path
    }

    private static func runProcess(_ executable: String, arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }
}
