// SPDX-License-Identifier: PolyForm-Strict-1.0.0
// Copyright (c) 2026 ClankerFarm

import AppKit
import Combine
import SwiftUI

final class ShelfPanel: NSPanel, ShelfPresentationWindow {
    let shelfPresentationID = UUID()
    weak var controller: ShelfWindowController?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if controller?.handleKeyDown(event) == true {
            return
        }
        super.keyDown(with: event)
    }

    override func flagsChanged(with event: NSEvent) {
        controller?.handleFlagsChanged(event)
        super.flagsChanged(with: event)
    }
}

final class ShelfWindowController: NSObject, NSWindowDelegate {
    static let compactSize = NSSize(width: 186, height: 186)
    static let detailSize = NSSize(width: 340, height: 380)
    static let dockedTabSize = NSSize(width: 16, height: 120)

    let session: ShelfSession
    let panel: ShelfPanel

    private var cancellables = Set<AnyCancellable>()
    private var retractWorkItem: DispatchWorkItem?
    private var dockCollapseWorkItem: DispatchWorkItem?
    private var instantActionsPanel: ShelfInstantActionsPanel?
    private var isPointerInside = false
    private var isSnapping = false
    private var preDockFrame: NSRect?
    private var preDetailOrigin: NSPoint?

    init(session: ShelfSession, initialFrame: NSRect) {
        self.session = session
        self.panel = ShelfPanel(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        super.init()

        panel.controller = self
        panel.delegate = self
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isMovable = true
        panel.isMovableByWindowBackground = true
        panel.acceptsMouseMovedEvents = true
        syncCollectionBehavior()

        let rootView = ShelfRootContainerView(session: session, controller: self)
        let hosting = NSHostingView(rootView: rootView)
        hosting.frame = NSRect(origin: .zero, size: initialFrame.size)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting

        observeSession()
    }

    func show(makeKey: Bool? = nil) {
        session.lastActivatedAt = Date()
        syncCollectionBehavior()
        let shouldMakeKey = makeKey ?? UserDefaults.standard.bool(forKey: DefaultsKey.shelfTakesFocusWhenShown)
        if shouldMakeKey {
            panel.makeKeyAndOrderFront(nil)
        } else {
            panel.orderFrontRegardless()
        }
    }

    func hide() {
        cancelTimers()
        hideInstantActions()
        panel.orderOut(nil)
    }

    func syncCollectionBehavior() {
        var behavior: NSWindow.CollectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        if !session.keepInOwnSpace {
            behavior.insert(.canJoinAllSpaces)
        }
        panel.collectionBehavior = behavior
    }

    private func observeSession() {
        session.$keepInOwnSpace
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.syncCollectionBehavior()
            }
            .store(in: &cancellables)

        session.$isDetailOpen
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] isDetail in
                self?.resizeForDetailMode(isDetail)
            }
            .store(in: &cancellables)

        session.$isDropTargeted
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] targeted in
                guard let self else { return }
                if targeted {
                    self.cancelRetract()
                    self.showInstantActionsIfNeeded()
                } else {
                    self.hideInstantActionsDelayed()
                }
            }
            .store(in: &cancellables)
    }

    // MARK: - Resizing & Positioning

    private func resizeForDetailMode(_ isDetail: Bool) {
        guard session.dockedEdge == nil || session.isDockExpanded else { return }
        let current = panel.frame
        let targetSize = isDetail ? Self.detailSize : Self.compactSize

        var newOrigin = current.origin
        if isDetail {
            preDetailOrigin = current.origin
            newOrigin.y -= (targetSize.height - current.height)
            newOrigin.x -= (targetSize.width - current.width) / 2
        } else if let saved = preDetailOrigin {
            newOrigin = saved
            preDetailOrigin = nil
        } else {
            newOrigin.y += (current.height - targetSize.height)
            newOrigin.x += (current.width - targetSize.width) / 2
        }

        let visible = (panel.screen ?? NSScreen.main)?.visibleFrame ?? NSScreen.screens.first?.visibleFrame ?? .zero
        if visible != .zero {
            newOrigin.x = min(max(newOrigin.x, visible.minX + 8), visible.maxX - targetSize.width - 8)
            newOrigin.y = min(max(newOrigin.y, visible.minY + 8), visible.maxY - targetSize.height - 8)
        }

        let targetFrame = NSRect(origin: newOrigin, size: targetSize)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.20
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(targetFrame, display: true)
        }
    }

    // MARK: - Docking & Retraction

    func dock(to edge: ShelfDockEdge) {
        cancelTimers()
        if session.dockedEdge == nil {
            preDockFrame = panel.frame
        }
        session.dockedEdge = edge
        session.isDockExpanded = false
        session.isRetracted = false
        session.isDetailOpen = false

        let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let occupied = ShelfService.shared.otherDockedFrames(excluding: session.id)
        let tabFrame = ShelfSlotDistributor.dockedTabFrame(on: edge, in: visible, avoiding: occupied)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(tabFrame, display: true)
        }
    }

    func dockToNearestEdge() {
        let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let edge: ShelfDockEdge = (panel.frame.midX < visible.midX) ? .left : .right
        dock(to: edge)
    }

    func undock() {
        guard session.dockedEdge != nil else { return }
        session.dockedEdge = nil
        session.isDockExpanded = false
        session.isRetracted = false
        let target = preDockFrame ?? ShelfService.shared.nextFloatingFrame(near: panel.frame.origin)
        preDockFrame = nil

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(target, display: true)
        }
    }

    func expandDocked(makeKey: Bool = false) {
        guard let edge = session.dockedEdge else { return }
        dockCollapseWorkItem?.cancel()
        dockCollapseWorkItem = nil
        session.isDockExpanded = true

        let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = session.isDetailOpen ? Self.detailSize : Self.compactSize
        let x: CGFloat = (edge == .left) ? (visible.minX + 10) : (visible.maxX - size.width - 10)
        let y = min(max(panel.frame.midY - size.height / 2, visible.minY + 12), visible.maxY - size.height - 12)
        let expandedFrame = NSRect(origin: NSPoint(x: x, y: y), size: size)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(expandedFrame, display: true)
        }
        if makeKey {
            panel.makeKeyAndOrderFront(nil)
        }
    }

    func collapseDocked() {
        guard let edge = session.dockedEdge, !session.isPinned, !session.isDropTargeted else { return }
        session.isDockExpanded = false
        session.isDetailOpen = false

        let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let occupied = ShelfService.shared.otherDockedFrames(excluding: session.id)
        let tabFrame = ShelfSlotDistributor.dockedTabFrame(on: edge, in: visible, avoiding: occupied)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.20
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(tabFrame, display: true)
        }
    }

    func handleDoubleClickEdge() {
        let raw = UserDefaults.standard.string(forKey: DefaultsKey.shelfDoubleClickEdgeAction) ?? ShelfDoubleClickEdgeAction.dock.rawValue
        let action = ShelfDoubleClickEdgeAction(rawValue: raw) ?? .dock
        switch action {
        case .dock:
            if session.dockedEdge != nil {
                undock()
            } else {
                dockToNearestEdge()
            }
        case .retract:
            retractNow()
        case .none:
            break
        }
    }

    func scheduleRetractAfterDropIfNeeded() {
        guard UserDefaults.standard.bool(forKey: DefaultsKey.shelfRetractAfterFirstDrop),
              !session.hasDroppedOnce,
              !session.isPinned,
              session.dockedEdge == nil else {
            session.hasDroppedOnce = true
            return
        }
        session.hasDroppedOnce = true
        cancelRetract()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isPointerInside, !self.session.isPinned, !self.session.isDetailOpen else { return }
            self.retractNow()
        }
        retractWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: work)
    }

    func retractNow() {
        session.isRetracted = true
        dockToNearestEdge()
    }

    func cancelRetract() {
        retractWorkItem?.cancel()
        retractWorkItem = nil
    }

    // MARK: - Pointer & Snapping

    func setPointerInside(_ inside: Bool) {
        isPointerInside = inside
        if inside {
            cancelRetract()
            dockCollapseWorkItem?.cancel()
            dockCollapseWorkItem = nil
            if session.dockedEdge != nil && !session.isDockExpanded {
                expandDocked()
            }
        } else if session.dockedEdge != nil && session.isDockExpanded && !session.isPinned && !session.isDetailOpen {
            let work = DispatchWorkItem { [weak self] in
                guard let self, !self.isPointerInside else { return }
                self.collapseDocked()
            }
            dockCollapseWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
        }
    }

    func windowDidMove(_ notification: Notification) {
        guard !isSnapping else { return }
        let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first
        if NSEvent.pressedMouseButtons != 0 {
            preDetailOrigin = nil
            if let edge = session.dockedEdge, session.isDockExpanded,
               let visible = screen?.visibleFrame {
                let draggedOut = (edge == .left && panel.frame.minX > visible.minX + 40)
                    || (edge == .right && panel.frame.maxX < visible.maxX - 40)
                if draggedOut {
                    session.dockedEdge = nil
                    session.isDockExpanded = false
                    session.isRetracted = false
                    preDockFrame = nil
                }
            }
        }
        guard session.dockedEdge == nil || session.isDockExpanded,
              UserDefaults.standard.bool(forKey: DefaultsKey.shelfSnapWindows),
              !NSEvent.modifierFlags.contains(.command) else { return }

        guard let screen else { return }
        let visible = screen.visibleFrame
        var frame = panel.frame
        let threshold: CGFloat = 14
        let inset: CGFloat = 12
        var snapped = false

        if abs(frame.minX - (visible.minX + inset)) < threshold {
            frame.origin.x = visible.minX + inset
            snapped = true
        } else if abs(frame.maxX - (visible.maxX - inset)) < threshold {
            frame.origin.x = visible.maxX - inset - frame.width
            snapped = true
        }

        if abs(frame.minY - (visible.minY + inset)) < threshold {
            frame.origin.y = visible.minY + inset
            snapped = true
        } else if abs(frame.maxY - (visible.maxY - inset)) < threshold {
            frame.origin.y = visible.maxY - inset - frame.height
            snapped = true
        }

        // Align with sibling shelf windows
        for other in ShelfService.shared.otherWindowFrames(excluding: session.id) {
            if abs(frame.minX - other.minX) < threshold {
                frame.origin.x = other.minX
                snapped = true
            }
            if abs(frame.maxY - other.maxY) < threshold {
                frame.origin.y = other.maxY - frame.height
                snapped = true
            }
        }

        if snapped {
            isSnapping = true
            panel.setFrame(frame, display: true)
            isSnapping = false
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        session.isOptionHeld = false
        if session.isDetailOpen,
           UserDefaults.standard.bool(forKey: DefaultsKey.shelfAutoCloseDetailView),
           !session.isProcessing {
            session.isDetailOpen = false
        }
        if session.isCommandBarOpen {
            session.isCommandBarOpen = false
        }
    }

    // MARK: - Instant Actions Dock

    func showInstantActionsIfNeeded() {
        guard UserDefaults.standard.bool(forKey: DefaultsKey.shelfInstantActionsEnabled),
              !session.isDetailOpen,
              session.dockedEdge == nil || session.isDockExpanded else { return }
        let ids = (UserDefaults.standard.stringArray(forKey: DefaultsKey.shelfInstantActionIDs) ?? ["airdrop", "compress", "copy", "mail", "messages"])
            .compactMap { ShelfActionID(rawValue: $0) }
        guard !ids.isEmpty else { return }

        if instantActionsPanel == nil {
            instantActionsPanel = ShelfInstantActionsPanel(session: session, parentController: self)
        }
        instantActionsPanel?.show(actions: ids, below: panel.frame)
    }

    func hideInstantActionsDelayed() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self else { return }
            if !self.session.isDropTargeted && !(self.instantActionsPanel?.isDropTargeted ?? false) {
                self.hideInstantActions()
            }
        }
    }

    func hideInstantActions() {
        instantActionsPanel?.orderOut(nil)
    }

    // MARK: - Keyboard Shortcuts

    func handleFlagsChanged(_ event: NSEvent) {
        let optionDown = event.modifierFlags.contains(.option)
        if session.isOptionHeld != optionDown {
            session.isOptionHeld = optionDown
        }
    }

    func handleKeyDown(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        // Space -> Quick Look
        if event.keyCode == 49 && mods.isEmpty {
            ShelfService.shared.performAction(.quickLook, on: session)
            return true
        }
        // Escape -> Close overlay or close shelf
        if event.keyCode == 53 && mods.isEmpty {
            if session.isCommandBarOpen {
                session.isCommandBarOpen = false
            } else if session.isDetailOpen {
                session.isDetailOpen = false
            } else {
                ShelfService.shared.closeShelf(session, clearContents: false)
            }
            return true
        }
        // Return -> Toggle detail view
        if event.keyCode == 36 && mods.isEmpty && !session.items.isEmpty {
            session.isDetailOpen.toggle()
            return true
        }

        if mods == .command {
            switch chars {
            case "k":
                session.isCommandBarOpen.toggle()
                return true
            case "c":
                ShelfService.shared.performAction(.copy, on: session)
                return true
            case "v":
                ShelfService.shared.performAction(.addFromClipboard, on: session)
                return true
            case "w":
                ShelfService.shared.closeShelf(session, clearContents: false)
                return true
            case "d":
                if session.dockedEdge != nil { undock() } else { dockToNearestEdge() }
                return true
            case "i":
                if !session.items.isEmpty { session.isDetailOpen.toggle() }
                return true
            case "a":
                if session.isDetailOpen {
                    session.selectedItemIDs = Set(session.items.map(\.id))
                    return true
                }
            default:
                break
            }
            if event.keyCode == 123 { // Left arrow
                dock(to: .left)
                return true
            }
            if event.keyCode == 124 { // Right arrow
                dock(to: .right)
                return true
            }
            if event.keyCode == 51 { // Backspace
                ShelfService.shared.performAction(.clearShelf, on: session)
                return true
            }
        }
        return false
    }

    private func cancelTimers() {
        retractWorkItem?.cancel()
        retractWorkItem = nil
        dockCollapseWorkItem?.cancel()
        dockCollapseWorkItem = nil
    }
}
