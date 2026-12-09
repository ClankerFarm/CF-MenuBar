// SPDX-License-Identifier: PolyForm-Strict-1.0.0
// Copyright (c) 2026 ClankerFarm

import AppKit
import CoreImage
import ImageIO
import PDFKit
import QuickLookUI
import UniformTypeIdentifiers
import Vision

// MARK: - Shelf Action Identifiers

enum ShelfActionID: String, CaseIterable, Identifiable, Codable {
    case quickLook
    case open
    case revealInFinder
    case copy
    case addFromClipboard
    case rename
    case batchRename
    case compress
    case moveToTrash
    case clearShelf
    case dockNearest
    case dockLeft
    case dockRight

    // Local macOS system share targets
    case airdrop
    case mail
    case messages

    // Local Image Operations
    case resizeImage
    case convertImage
    case compressImage
    case stripImageMetadata
    case extractTextOCR
    case imagesToPDF
    case stitchImagesHorizontal
    case stitchImagesVertical
    case setDesktopPicture

    // Local PDF Operations
    case mergePDFs
    case protectPDF

    var id: String { rawValue }

    var title: String {
        switch self {
        case .quickLook: return "Quick Look"
        case .open: return "Open"
        case .revealInFinder: return "Show in Finder"
        case .copy: return "Copy"
        case .addFromClipboard: return "Add From Clipboard"
        case .rename: return "Rename File…"
        case .batchRename: return "Batch Rename…"
        case .compress: return "Compress"
        case .moveToTrash: return "Move to Trash"
        case .clearShelf: return "Clear Shelf"
        case .dockNearest: return "Dock to Edge"
        case .dockLeft: return "Dock to Left Edge"
        case .dockRight: return "Dock to Right Edge"
        case .airdrop: return "AirDrop"
        case .mail: return "Mail"
        case .messages: return "Messages"
        case .resizeImage: return "Resize Image…"
        case .convertImage: return "Convert Image…"
        case .compressImage: return "Compress Image"
        case .stripImageMetadata: return "Remove Image Metadata"
        case .extractTextOCR: return "Recognize Text (OCR)"
        case .imagesToPDF: return "Convert Images to PDF"
        case .stitchImagesHorizontal: return "Stitch Images Horizontally"
        case .stitchImagesVertical: return "Stitch Images Vertically"
        case .setDesktopPicture: return "Set as Desktop Picture"
        case .mergePDFs: return "Merge PDFs"
        case .protectPDF: return "Add Password to PDF…"
        }
    }

    var systemImage: String {
        switch self {
        case .quickLook: return "eye"
        case .open: return "arrow.up.forward.app"
        case .revealInFinder: return "folder"
        case .copy: return "doc.on.doc"
        case .addFromClipboard: return "clipboard"
        case .rename, .batchRename: return "pencil"
        case .compress: return "archivebox"
        case .moveToTrash: return "trash"
        case .clearShelf: return "xmark.bin"
        case .dockNearest, .dockLeft, .dockRight: return "sidebar.right"
        case .airdrop: return "dot.radiowaves.left.and.right"
        case .mail: return "envelope"
        case .messages: return "message"
        case .resizeImage: return "arrow.up.left.and.arrow.down.right"
        case .convertImage: return "arrow.triangle.2.circlepath"
        case .compressImage: return "photo.badge.arrow.down"
        case .stripImageMetadata: return "shield.lefthalf.filled"
        case .extractTextOCR: return "text.viewfinder"
        case .imagesToPDF: return "doc.richtext"
        case .stitchImagesHorizontal: return "rectangle.split.2x1"
        case .stitchImagesVertical: return "rectangle.split.1x2"
        case .setDesktopPicture: return "desktopcomputer"
        case .mergePDFs: return "doc.on.doc.fill"
        case .protectPDF: return "lock.doc"
        }
    }

    var category: String {
        switch self {
        case .airdrop, .mail, .messages:
            return "Share Actions"
        case .resizeImage, .convertImage, .compressImage, .stripImageMetadata,
             .extractTextOCR, .imagesToPDF, .stitchImagesHorizontal, .stitchImagesVertical, .setDesktopPicture:
            return "Image Actions"
        case .mergePDFs, .protectPDF:
            return "PDF Actions"
        default:
            return "General Actions"
        }
    }

    var searchKeywords: [String] {
        switch self {
        case .compress: return ["zip", "archive", "compress"]
        case .extractTextOCR: return ["ocr", "text", "recognize", "copy"]
        case .stripImageMetadata: return ["exif", "metadata", "privacy", "remove"]
        case .mergePDFs: return ["stitch", "combine", "pdf", "merge"]
        case .protectPDF: return ["password", "encrypt", "lock", "pdf"]
        case .revealInFinder: return ["finder", "reveal", "show"]
        default: return []
        }
    }

    static var instantActionCandidates: [ShelfActionID] {
        [
            .airdrop, .mail, .messages,
            .compress, .copy, .moveToTrash,
            .compressImage, .stripImageMetadata, .extractTextOCR,
            .imagesToPDF, .stitchImagesHorizontal, .stitchImagesVertical,
            .mergePDFs, .setDesktopPicture
        ]
    }
}

// MARK: - Quick Look Controller

final class ShelfQuickLookController: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = ShelfQuickLookController()
    private var urls: [URL] = []

    func preview(_ urls: [URL]) {
        let existing = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existing.isEmpty else { return }
        self.urls = existing

        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.delegate = self
        panel.currentPreviewItemIndex = 0
        if panel.isVisible {
            panel.reloadData()
        } else {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        }
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        urls.count
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        urls[index] as NSURL
    }
}

// MARK: - Local File Operations Engine

enum ShelfFileOperations {
    static var actionsOutputDirectory: URL {
        let base = PrivateFileStore.containerURL?.appendingPathComponent("ShelfActionsOutput", isDirectory: true)
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("CFMenuShelfActionsOutput", isDirectory: true)
        PrivateFileStore.createDirectory(at: base)
        return base
    }

    static func openWithApplications(for urls: [URL]) -> [ShelfMenuApplication] {
        guard let first = urls.first else { return [] }
        let appURLs = NSWorkspace.shared.urlsForApplications(toOpen: first)
        var seen = Set<String>()
        var result: [ShelfMenuApplication] = []
        for appURL in appURLs {
            let path = appURL.path
            guard seen.insert(path).inserted else { continue }
            let name = FileManager.default.displayName(atPath: path)
            let icon = NSWorkspace.shared.icon(forFile: path)
            icon.size = NSSize(width: 16, height: 16)
            result.append(ShelfMenuApplication(url: appURL, name: name, icon: icon))
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func uniqueOutputURL(named filename: String, in directory: URL? = nil) -> URL {
        let dir = directory ?? actionsOutputDirectory
        let ext = (filename as NSString).pathExtension
        let stem = (filename as NSString).deletingPathExtension
        var candidate = dir.appendingPathComponent(filename)
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let nextName = ext.isEmpty ? "\(stem) \(index)" : "\(stem) \(index).\(ext)"
            candidate = dir.appendingPathComponent(nextName)
            index += 1
        }
        return candidate
    }

    static func performSystemShare(_ action: ShelfActionID, urls: [URL]) -> Bool {
        guard !urls.isEmpty else { return false }
        let serviceName: NSSharingService.Name
        switch action {
        case .airdrop: serviceName = .sendViaAirDrop
        case .mail: serviceName = .composeEmail
        case .messages: serviceName = .composeMessage
        default: return false
        }
        guard let service = NSSharingService(named: serviceName),
              service.canPerform(withItems: urls) else {
            return false
        }
        NSApp.activate(ignoringOtherApps: true)
        service.perform(withItems: urls)
        return true
    }

    static func copyItemsToPasteboard(_ items: [ShelfItem]) {
        let pb = NSPasteboard.general
        pb.clearContents()
        var objects: [any NSPasteboardWriting] = []
        for item in items {
            switch item.payload {
            case let .file(url):
                objects.append(url as NSURL)
            case let .link(url):
                objects.append(url as NSURL)
            case let .text(text):
                objects.append(text as NSString)
            case let .batch(children):
                for child in children {
                    if let url = child.fileURL {
                        objects.append(url as NSURL)
                    } else if case let .text(text) = child.payload {
                        objects.append(text as NSString)
                    }
                }
            }
        }
        if !objects.isEmpty {
            pb.writeObjects(objects)
        }
    }

    static func zipFiles(_ urls: [URL]) throws -> URL {
        guard !urls.isEmpty else { throw NSError(domain: "ShelfFileOperations", code: 1, userInfo: [NSLocalizedDescriptionKey: "No files to compress."]) }
        let archiveName: String
        if urls.count == 1, let first = urls.first {
            let stem = first.deletingPathExtension().lastPathComponent
            archiveName = "\(stem).zip"
        } else {
            archiveName = "Archive.zip"
        }
        let destination = uniqueOutputURL(named: archiveName)

        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("cf-zip-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }

        for url in urls {
            let target = uniqueOutputURL(named: url.lastPathComponent, in: staging)
            try FileManager.default.copyItem(at: url, to: target)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--sequesterRsrc", staging.path, destination.path]
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            throw NSError(domain: "ShelfFileOperations", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "Compression failed."])
        }
        return destination
    }

    // MARK: - Image Operations

    static func imageURLs(from urls: [URL]) -> [URL] {
        urls.filter { url in
            guard !url.hasDirectoryPath,
                  let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType else { return false }
            return type.conforms(to: .image)
        }
    }

    static func pdfURLs(from urls: [URL]) -> [URL] {
        urls.filter { url in
            guard !url.hasDirectoryPath,
                  let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType else { return false }
            return type.conforms(to: .pdf)
        }
    }

    static func compressImages(_ urls: [URL], quality: CGFloat = 0.72) throws -> [URL] {
        let images = imageURLs(from: urls)
        guard !images.isEmpty else { return [] }
        var outputs: [URL] = []
        for url in images {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
            let stem = url.deletingPathExtension().lastPathComponent
            let outURL = uniqueOutputURL(named: "\(stem)-compressed.jpg")
            guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { continue }
            let props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
            CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
            if CGImageDestinationFinalize(dest) {
                outputs.append(outURL)
            }
        }
        return outputs
    }

    static func convertImages(_ urls: [URL], to format: UTType) throws -> [URL] {
        let images = imageURLs(from: urls)
        guard !images.isEmpty else { return [] }
        let ext = format.preferredFilenameExtension ?? "png"
        var outputs: [URL] = []
        for url in images {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
            let stem = url.deletingPathExtension().lastPathComponent
            let outURL = uniqueOutputURL(named: "\(stem).\(ext)")
            guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, format.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(dest, cgImage, nil)
            if CGImageDestinationFinalize(dest) {
                outputs.append(outURL)
            }
        }
        return outputs
    }

    static func resizeImages(_ urls: [URL], maxDimension: CGFloat) throws -> [URL] {
        let images = imageURLs(from: urls)
        guard !images.isEmpty, maxDimension > 0 else { return [] }
        var outputs: [URL] = []
        for url in images {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { continue }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(maxDimension)
            ]
            guard let resized = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { continue }
            let ext = url.pathExtension.isEmpty ? "png" : url.pathExtension
            let stem = url.deletingPathExtension().lastPathComponent
            let outURL = uniqueOutputURL(named: "\(stem)-\(Int(maxDimension))px.\(ext)")
            let type = (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType) ?? .png
            guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, type.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(dest, resized, nil)
            if CGImageDestinationFinalize(dest) {
                outputs.append(outURL)
            }
        }
        return outputs
    }

    static func stripImageMetadata(_ urls: [URL]) throws -> [URL] {
        let images = imageURLs(from: urls)
        guard !images.isEmpty else { return [] }
        var outputs: [URL] = []
        for url in images {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
            let ext = url.pathExtension.isEmpty ? "png" : url.pathExtension
            let stem = url.deletingPathExtension().lastPathComponent
            let outURL = uniqueOutputURL(named: "\(stem)-clean.\(ext)")
            let type = (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType) ?? .png
            guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, type.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(dest, cgImage, nil)
            if CGImageDestinationFinalize(dest) {
                outputs.append(outURL)
            }
        }
        return outputs
    }

    static func extractTextOCR(_ urls: [URL]) -> String {
        let images = imageURLs(from: urls)
        var collected: [String] = []
        for url in images {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try? handler.perform([request])
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            if !lines.isEmpty {
                collected.append(lines.joined(separator: "\n"))
            }
        }
        return collected.joined(separator: "\n\n")
    }

    static func convertImagesToPDF(_ urls: [URL]) -> URL? {
        let images = imageURLs(from: urls)
        guard !images.isEmpty else { return nil }
        let pdf = PDFDocument()
        for url in images {
            guard let nsImage = NSImage(contentsOf: url),
                  let page = PDFPage(image: nsImage) else { continue }
            pdf.insert(page, at: pdf.pageCount)
        }
        guard pdf.pageCount > 0 else { return nil }
        let stem = images.count == 1 ? images[0].deletingPathExtension().lastPathComponent : "Images"
        let outURL = uniqueOutputURL(named: "\(stem).pdf")
        return pdf.write(to: outURL) ? outURL : nil
    }

    static func stitchImages(_ urls: [URL], horizontal: Bool) -> URL? {
        let images = imageURLs(from: urls).compactMap { NSImage(contentsOf: $0) }
        guard images.count >= 2 else { return nil }

        let totalWidth: CGFloat
        let totalHeight: CGFloat
        if horizontal {
            totalWidth = images.reduce(0) { $0 + $1.size.width }
            totalHeight = images.map(\.size.height).max() ?? 0
        } else {
            totalWidth = images.map(\.size.width).max() ?? 0
            totalHeight = images.reduce(0) { $0 + $1.size.height }
        }
        guard totalWidth > 0, totalHeight > 0 else { return nil }

        let canvas = NSImage(size: NSSize(width: totalWidth, height: totalHeight))
        canvas.lockFocus()
        var cursor: CGFloat = horizontal ? 0 : totalHeight
        for img in images {
            if horizontal {
                let y = (totalHeight - img.size.height) / 2
                img.draw(in: NSRect(x: cursor, y: y, width: img.size.width, height: img.size.height))
                cursor += img.size.width
            } else {
                cursor -= img.size.height
                let x = (totalWidth - img.size.width) / 2
                img.draw(in: NSRect(x: x, y: cursor, width: img.size.width, height: img.size.height))
            }
        }
        canvas.unlockFocus()

        guard let tiff = canvas.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return nil }
        let outURL = uniqueOutputURL(named: "Stitched.png")
        do {
            try png.write(to: outURL, options: .atomic)
            return outURL
        } catch {
            return nil
        }
    }

    static func setDesktopPicture(_ url: URL) -> Bool {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return false }
        do {
            try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [:])
            return true
        } catch {
            return false
        }
    }

    // MARK: - PDF Operations

    static func mergePDFs(_ urls: [URL]) -> URL? {
        let pdfs = pdfURLs(from: urls)
        guard pdfs.count >= 2 else { return nil }
        let merged = PDFDocument()
        for url in pdfs {
            guard let doc = PDFDocument(url: url) else { continue }
            for idx in 0..<doc.pageCount {
                if let page = doc.page(at: idx) {
                    merged.insert(page, at: merged.pageCount)
                }
            }
        }
        guard merged.pageCount > 0 else { return nil }
        let outURL = uniqueOutputURL(named: "Merged.pdf")
        return merged.write(to: outURL) ? outURL : nil
    }

    static func protectPDF(_ url: URL, password: String) -> URL? {
        guard let doc = PDFDocument(url: url), !password.isEmpty else { return nil }
        let stem = url.deletingPathExtension().lastPathComponent
        let outURL = uniqueOutputURL(named: "\(stem)-protected.pdf")
        let options: [PDFDocumentWriteOption: Any] = [
            .userPasswordOption: password,
            .ownerPasswordOption: password
        ]
        return doc.write(to: outURL, withOptions: options) ? outURL : nil
    }

    // MARK: - Rename Validation

    static func validateFilename(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "Enter a valid filename." }
        if trimmed.contains("/") || trimmed.contains(":") {
            return "The filename contains a character that cannot be used."
        }
        if trimmed.utf8.count > 255 {
            return "The filename is too long."
        }
        return nil
    }
}
