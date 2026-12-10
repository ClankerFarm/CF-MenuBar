// SPDX-License-Identifier: PolyForm-Strict-1.0.0
// Copyright (c) 2026 ClankerFarm

import AppKit
import SwiftUI

struct ShelfDetailView: View {
    @ObservedObject var session: ShelfSession
    weak var controller: ShelfWindowController? = nil
    @ObservedObject private var shelfService = ShelfService.shared
    @State private var shareAnchor = ShelfSharePickerAnchor.Anchor()
    @State private var renamingItem: ShelfItem?
    @State private var renameText: String = ""
    @State private var renameError: String?

    private var items: [ShelfItem] { session.sortedItems }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().opacity(0.35)
            contentArea
            Divider().opacity(0.35)
            footerBar
        }
        .sheet(item: $renamingItem) { item in
            renameSheet(for: item)
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Button {
                session.isDetailOpen = false
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 24, height: 24)
                    .background(Color.primary.opacity(0.08), in: Circle())
            }
            .buttonStyle(.plain)
            .help("Show the previous screen")

            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.displayTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    if !session.selectedItemIDs.isEmpty {
                        Text("Selected: \(session.selectedItemIDs.count)")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    } else {
                        Text(session.subtitleText)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
                .allowsHitTesting(false)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(ShelfWindowDragHandle(controller: controller))

            Menu {
                ForEach(ShelfSortMode.allCases) { mode in
                    Button {
                        session.sortMode = mode
                    } label: {
                        HStack {
                            Text(mode.title)
                            if session.sortMode == mode {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 11))
                    .frame(width: 24, height: 24)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Sort By")

            HStack(spacing: 2) {
                Button {
                    session.displayMode = .grid
                } label: {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 11))
                        .frame(width: 22, height: 22)
                        .background(session.displayMode == .grid ? Color.primary.opacity(0.14) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Show files as icons")

                Button {
                    session.displayMode = .list
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 11))
                        .frame(width: 22, height: 22)
                        .background(session.displayMode == .list ? Color.primary.opacity(0.14) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Show files in a list")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    @ViewBuilder
    private var contentArea: some View {
        if items.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "tray")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(.secondary)
                Text("No content")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .allowsHitTesting(false)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(ShelfWindowDragHandle(controller: controller))
        } else {
            ScrollView {
                if session.displayMode == .grid {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 84, maximum: 98), spacing: 10)], spacing: 10) {
                        ForEach(items) { item in
                            detailGridCell(item)
                        }
                    }
                    .padding(12)
                } else {
                    LazyVStack(spacing: 4) {
                        ForEach(items) { item in
                            detailListRow(item)
                        }
                    }
                    .padding(8)
                }
            }
        }
    }

    private func detailGridCell(_ item: ShelfItem) -> some View {
        let selected = session.selectedItemIDs.contains(item.id)
        return VStack(spacing: 5) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06))
                Image(nsImage: item.icon)
                    .resizable()
                    .aspectRatio(contentMode: item.hasContentThumbnail ? .fill : .fit)
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .frame(width: 78, height: 68)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 1.5)
            )
            .overlay(
                ShelfItemDragSourceOverlay(
                    session: session,
                    item: item,
                    onClick: { toggleSelect(item) },
                    onDoubleClick: { ShelfService.shared.performDoubleClick(on: item, in: session) }
                )
            )

            Text(item.title)
                .font(.system(size: 10.5))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(width: 82)
        }
        .contextMenu { itemContextMenu(for: item) }
    }

    private func detailListRow(_ item: ShelfItem) -> some View {
        let selected = session.selectedItemIDs.contains(item.id)
        return HStack(spacing: 8) {
            Image(nsImage: item.icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 24, height: 24)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))

            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                if item.fileSize > 0 {
                    Text(ByteCountFormatter.string(fromByteCount: item.fileSize, countStyle: .file))
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.18) : Color.clear)
        )
        .overlay(
            ShelfItemDragSourceOverlay(
                session: session,
                item: item,
                onClick: { toggleSelect(item) },
                onDoubleClick: { ShelfService.shared.performDoubleClick(on: item, in: session) }
            )
        )
        .contextMenu { itemContextMenu(for: item) }
    }

    @ViewBuilder
    private func itemContextMenu(for item: ShelfItem) -> some View {
        if let url = item.fileURL {
            Button("Quick Look") {
                ShelfQuickLookController.shared.preview([url])
            }
            Button("Open") {
                NSWorkspace.shared.open(url)
            }
            let apps = ShelfFileOperations.openWithApplications(for: [url])
            if !apps.isEmpty {
                Menu("Open With") {
                    ForEach(apps) { app in
                        Button(app.name) {
                            NSWorkspace.shared.open([url], withApplicationAt: app.url, configuration: NSWorkspace.OpenConfiguration())
                        }
                    }
                }
            }
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
            Divider()
            Button("Rename File…") {
                renameText = url.lastPathComponent
                renameError = nil
                renamingItem = item
            }
            Divider()
        }

        Button("Move to New Shelf") {
            let targets = targetItems(for: item)
            ShelfService.shared.moveItemsToNewShelf(targets, from: session)
        }
        Button("Show in New Shelf") {
            let targets = targetItems(for: item)
            ShelfService.shared.copyItemsToNewShelf(targets)
        }
        Divider()
        Button("Remove From Shelf") {
            let targets = targetItems(for: item)
            ShelfService.shared.removeItems(targets, from: session)
        }
        if item.fileURL != nil {
            Button("Move to Trash", role: .destructive) {
                let targets = targetItems(for: item)
                ShelfService.shared.trashItems(targets, from: session)
            }
        }
    }

    private func targetItems(for item: ShelfItem) -> [ShelfItem] {
        if session.selectedItemIDs.contains(item.id) {
            return session.sortedItems.filter { session.selectedItemIDs.contains($0.id) }
        }
        return [item]
    }

    private func toggleSelect(_ item: ShelfItem) {
        let flags = NSApp.currentEvent?.modifierFlags ?? []
        if flags.contains(.command) {
            if session.selectedItemIDs.contains(item.id) {
                session.selectedItemIDs.remove(item.id)
            } else {
                session.selectedItemIDs.insert(item.id)
            }
        } else {
            session.selectedItemIDs = [item.id]
        }
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            Button {
                session.isCommandBarOpen = true
            } label: {
                Label("Actions", systemImage: "ellipsis.circle")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                let urls = session.activeFileURLs
                if !urls.isEmpty {
                    shareAnchor.present(urls)
                }
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 11))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(session.activeFileURLs.isEmpty)
            .background(ShelfSharePickerAnchor(anchor: shareAnchor))

            ShelfWindowDragHandle(controller: controller)
                .frame(maxWidth: .infinity)
                .frame(height: 26)

            Button {
                ShelfService.shared.performAction(.clearShelf, on: session)
            } label: {
                Text("Clear Shelf")
                    .font(.system(size: 11))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(session.items.isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func renameSheet(for item: ShelfItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename File")
                .font(.headline)
            TextField("Filename", text: $renameText)
                .textFieldStyle(.roundedBorder)
            if let renameError {
                Text(renameError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel") {
                    renamingItem = nil
                }
                Button("Save") {
                    if let error = ShelfFileOperations.validateFilename(renameText) {
                        renameError = error
                        return
                    }
                    if let error = ShelfService.shared.renameItem(item, to: renameText, in: session) {
                        renameError = error
                    } else {
                        renamingItem = nil
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 280)
    }
}

private struct ShelfItemDragSourceOverlay: NSViewRepresentable {
    let session: ShelfSession
    let item: ShelfItem
    let onClick: () -> Void
    let onDoubleClick: () -> Void

    func makeNSView(context: Context) -> ShelfItemDragNSView {
        let view = ShelfItemDragNSView()
        view.session = session
        view.item = item
        view.onClick = onClick
        view.onDoubleClick = onDoubleClick
        return view
    }

    func updateNSView(_ nsView: ShelfItemDragNSView, context: Context) {
        nsView.session = session
        nsView.item = item
        nsView.onClick = onClick
        nsView.onDoubleClick = onDoubleClick
    }
}

private final class ShelfItemDragNSView: NSView, NSDraggingSource {
    weak var session: ShelfSession?
    var item: ShelfItem?
    var onClick: (() -> Void)?
    var onDoubleClick: (() -> Void)?

    private var mouseDownPoint: NSPoint?
    private var didStartDrag = false

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        didStartDrag = false
        if event.clickCount == 2 {
            onDoubleClick?()
        } else {
            onClick?()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag, let start = mouseDownPoint, let session, let item else { return }
        let current = convert(event.locationInWindow, from: nil)
        guard hypot(current.x - start.x, current.y - start.y) > 4 else { return }
        didStartDrag = true

        let dragItems: [ShelfItem]
        if session.selectedItemIDs.contains(item.id) {
            let selected = session.sortedItems.filter { session.selectedItemIDs.contains($0.id) }
            dragItems = selected.isEmpty ? [item] : selected
        } else {
            dragItems = [item]
        }

        let draggingItems = ShelfService.shared.makeNSDraggingItems(for: dragItems, anchorPoint: current)
        guard !draggingItems.isEmpty else { return }
        ShelfService.shared.beginOutboundDrag(session: session, items: dragItems)
        beginDraggingSession(with: draggingItems, event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        if UserDefaults.standard.bool(forKey: DefaultsKey.shelfAlwaysCopyOnDrag) {
            return .copy
        }
        return context == .outsideApplication ? [.copy, .move] : [.copy, .move]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        ShelfService.shared.finishOutboundDrag(operation: operation)
    }
}
