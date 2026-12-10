// SPDX-License-Identifier: PolyForm-Strict-1.0.0
// Copyright (c) 2026 ClankerFarm

import AppKit
import SwiftUI

/// Passive global mouse & modifier monitor that triggers shelves on:
/// 1. Shake gesture while dragging
/// 2. Holding a configured modifier key while dragging
/// 3. Dragging into the MacBook notch region (when enabled and not routed to the Notch Island)
///
/// Requires zero Accessibility permissions.
final class ShelfGestureMonitor {
    var onSummonAtCursor: (() -> Void)?
    var onNotchDropHoverChanged: ((Bool, NSRect?) -> Void)?
    var onNotchDropped: ((NSPoint) -> Void)?
    var isInternalDragActive: (() -> Bool)?
    var isWindowDragActive: (() -> Bool)?
    var isExcludedApp: ((String?) -> Bool)?

    private var globalMonitor: Any?
    private var localMonitor: Any?

    private var lastDragPasteboardChangeCount: Int = NSPasteboard(name: .drag).changeCount
    private var dragActive: Bool = false
    private var lastSummonTime: Date = .distantPast

    // Shake detection state
    private struct MotionSample {
        let time: TimeInterval
        let dx: CGFloat
        let dy: CGFloat
    }
    private var lastDragLocation: NSPoint?
    private var samples: [MotionSample] = []
    private var reversalCount: Int = 0
    private var currentDirX: CGFloat = 0
    private var currentDirY: CGFloat = 0
    private var accumulatedSegment: CGFloat = 0

    // Modifier key trigger
    private var modifierTimer: DispatchWorkItem?
    private var triggeredByModifierInCurrentDrag = false

    // Notch highlight state
    private var notchOverlayWindow: ShelfNotchHighlightWindow?
    private var isHoveringNotch = false

    func start() {
        stop()
        lastDragPasteboardChangeCount = NSPasteboard(name: .drag).changeCount

        globalMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDragged, .leftMouseUp, .flagsChanged, .mouseMoved]
        ) { [weak self] event in
            DispatchQueue.main.async {
                self?.handleEvent(event)
            }
        }

        localMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDragged, .leftMouseUp, .flagsChanged]
        ) { [weak self] event in
            self?.handleEvent(event)
            return event
        }
    }

    func stop() {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        resetDragState()
    }

    deinit {
        stop()
    }

    private func handleEvent(_ event: NSEvent) {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: DefaultsKey.shelfEnabled) else {
            resetDragState()
            return
        }

        if isWindowDragActive?() == true || event.window is ShelfPanel {
            if dragActive {
                resetDragState()
            }
            return
        }

        switch event.type {
        case .leftMouseDragged:
            let currentChangeCount = NSPasteboard(name: .drag).changeCount
            if currentChangeCount != lastDragPasteboardChangeCount {
                lastDragPasteboardChangeCount = currentChangeCount
                dragActive = true
            } else if !dragActive {
                // Some apps start a drag slightly after mouseDragged begins.
                if let prev = lastDragLocation, hypot(event.locationInWindow.x - prev.x, event.locationInWindow.y - prev.y) > 4 {
                    if NSPasteboard(name: .drag).types?.isEmpty == false {
                        dragActive = true
                    }
                }
            }

            let mouseLocation = NSEvent.mouseLocation
            if NotchSupport.revealsShelfDrag() {
                NotchService.shared.fileDragChanged(
                    true,
                    internalDrag: isInternalDragActive?() ?? false
                )
            }

            guard dragActive, !(isInternalDragActive?() ?? false) else {
                lastDragLocation = mouseLocation
                return
            }

            let frontBundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            let excluded = isExcludedApp?(frontBundle) ?? false

            if !excluded {
                if defaults.bool(forKey: DefaultsKey.shelfShakeToOpen) {
                    processShakeSample(at: mouseLocation, timestamp: event.timestamp)
                }
                if defaults.bool(forKey: DefaultsKey.shelfModifierTriggerEnabled) {
                    checkModifierTrigger(flags: event.modifierFlags)
                }
            }

            if defaults.bool(forKey: DefaultsKey.shelfNotchDropEnabled) {
                updateNotchDragHover(at: mouseLocation)
            } else {
                hideNotchOverlay()
            }

            lastDragLocation = mouseLocation

        case .flagsChanged:
            if dragActive,
               !(isInternalDragActive?() ?? false),
               defaults.bool(forKey: DefaultsKey.shelfModifierTriggerEnabled) {
                let frontBundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
                if !(isExcludedApp?(frontBundle) ?? false) {
                    checkModifierTrigger(flags: event.modifierFlags)
                }
            }

        case .leftMouseUp:
            if dragActive {
                let mouseLocation = NSEvent.mouseLocation
                if isHoveringNotch,
                   defaults.bool(forKey: DefaultsKey.shelfNotchDropEnabled) {
                    onNotchDropped?(mouseLocation)
                }
            }
            if NotchSupport.revealsShelfDrag() {
                NotchService.shared.fileDragChanged(false, internalDrag: false)
            }
            resetDragState()

        default:
            break
        }
    }

    private func resetDragState() {
        dragActive = false
        lastDragLocation = nil
        samples.removeAll()
        reversalCount = 0
        currentDirX = 0
        currentDirY = 0
        accumulatedSegment = 0
        modifierTimer?.cancel()
        modifierTimer = nil
        triggeredByModifierInCurrentDrag = false
        hideNotchOverlay()
    }

    // MARK: - Shake Detection

    private func processShakeSample(at point: NSPoint, timestamp: TimeInterval) {
        guard Date().timeIntervalSince(lastSummonTime) > 0.7 else { return }
        guard let prev = lastDragLocation else {
            lastDragLocation = point
            return
        }

        let dx = point.x - prev.x
        let dy = point.y - prev.y
        let dist = hypot(dx, dy)
        guard dist >= 2 else { return }

        let sensitivityRaw = UserDefaults.standard.string(forKey: DefaultsKey.shelfShakeSensitivity) ?? ShelfShakeSensitivity.normal.rawValue
        let sensitivity = ShelfShakeSensitivity(rawValue: sensitivityRaw) ?? .normal

        samples.append(MotionSample(time: timestamp, dx: dx, dy: dy))
        let cutoff = timestamp - sensitivity.windowDuration
        samples.removeAll { $0.time < cutoff }

        // Recompute direction reversals over the rolling window
        var reversals = 0
        var segDist: CGFloat = 0
        var dirX: CGFloat = 0
        var dirY: CGFloat = 0

        for s in samples {
            let sDist = hypot(s.dx, s.dy)
            if dirX == 0 && dirY == 0 {
                dirX = s.dx
                dirY = s.dy
                segDist = sDist
                continue
            }
            let dot = dirX * s.dx + dirY * s.dy
            if dot < 0 {
                if segDist >= sensitivity.minimumSegmentDistance {
                    reversals += 1
                    segDist = sDist
                    dirX = s.dx
                    dirY = s.dy
                } else {
                    segDist += sDist
                }
            } else {
                segDist += sDist
                dirX = s.dx
                dirY = s.dy
            }
        }

        if reversals >= sensitivity.requiredReversals {
            lastSummonTime = Date()
            samples.removeAll()
            onSummonAtCursor?()
        }
    }

    // MARK: - Modifier Key Trigger

    private func checkModifierTrigger(flags: NSEvent.ModifierFlags) {
        guard !triggeredByModifierInCurrentDrag else { return }
        let keyRaw = UserDefaults.standard.string(forKey: DefaultsKey.shelfModifierTriggerKey) ?? ShelfModifierTrigger.command.rawValue
        let trigger = ShelfModifierTrigger(rawValue: keyRaw) ?? .command
        if flags.contains(trigger.flag) {
            if modifierTimer == nil {
                let item = DispatchWorkItem { [weak self] in
                    guard let self, self.dragActive, !self.triggeredByModifierInCurrentDrag else { return }
                    guard Date().timeIntervalSince(self.lastSummonTime) > 0.6 else { return }
                    self.triggeredByModifierInCurrentDrag = true
                    self.lastSummonTime = Date()
                    self.onSummonAtCursor?()
                }
                modifierTimer = item
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: item)
            }
        } else {
            modifierTimer?.cancel()
            modifierTimer = nil
        }
    }

    // MARK: - Notch Drop Zone

    private func updateNotchDragHover(at point: NSPoint) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }),
              let notchRect = notchRect(for: screen) else {
            hideNotchOverlay()
            return
        }

        let hitRect = notchRect.insetBy(dx: -36, dy: -28)
        let hovered = hitRect.contains(point)
        isHoveringNotch = hovered

        let modeRaw = UserDefaults.standard.string(forKey: DefaultsKey.shelfNotchDropHighlight) ?? ShelfNotchHighlightMode.hover.rawValue
        let mode = ShelfNotchHighlightMode(rawValue: modeRaw) ?? .hover

        switch mode {
        case .never:
            hideNotchOverlay(keepHoverState: true)
        case .hover:
            if hovered {
                showNotchOverlay(around: notchRect, active: true)
            } else {
                hideNotchOverlay(keepHoverState: true)
            }
        case .always:
            showNotchOverlay(around: notchRect, active: hovered)
        }
        onNotchDropHoverChanged?(hovered, notchRect)
    }

    private func notchRect(for screen: NSScreen) -> NSRect? {
        let topInset = screen.safeAreaInsets.top
        guard topInset > 0,
              let left = screen.auxiliaryTopLeftArea,
              let right = screen.auxiliaryTopRightArea else {
            return nil
        }
        let width = max(120, right.minX - left.maxX)
        let x = left.maxX
        let y = screen.frame.maxY - topInset
        return NSRect(x: x, y: y, width: width, height: topInset)
    }

    private func showNotchOverlay(around rect: NSRect, active: Bool) {
        let targetFrame = NSRect(
            x: rect.minX - 18,
            y: rect.minY - 10,
            width: rect.width + 36,
            height: rect.height + 10
        )
        if notchOverlayWindow == nil {
            notchOverlayWindow = ShelfNotchHighlightWindow(contentRect: targetFrame)
        }
        notchOverlayWindow?.setFrame(targetFrame, display: true)
        notchOverlayWindow?.setHighlighted(active)
        notchOverlayWindow?.orderFrontRegardless()
    }

    private func hideNotchOverlay(keepHoverState: Bool = false) {
        if !keepHoverState {
            isHoveringNotch = false
        }
        notchOverlayWindow?.orderOut(nil)
    }
}

private final class ShelfNotchHighlightWindow: NSPanel {
    private let borderLayer = CAShapeLayer()

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = .statusBar + 2
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let host = NSView(frame: NSRect(origin: .zero, size: contentRect.size))
        host.wantsLayer = true
        host.autoresizingMask = [.width, .height]
        borderLayer.lineWidth = 2
        borderLayer.cornerRadius = 14
        borderLayer.fillColor = NSColor.controlAccentColor.withAlphaComponent(0.16).cgColor
        borderLayer.strokeColor = NSColor.controlAccentColor.withAlphaComponent(0.85).cgColor
        host.layer?.addSublayer(borderLayer)
        contentView = host
    }

    func setHighlighted(_ active: Bool) {
        borderLayer.frame = contentView?.bounds ?? .zero
        borderLayer.path = CGPath(roundedRect: borderLayer.bounds.insetBy(dx: 2, dy: 2), cornerWidth: 14, cornerHeight: 14, transform: nil)
        borderLayer.fillColor = NSColor.controlAccentColor.withAlphaComponent(active ? 0.30 : 0.14).cgColor
        borderLayer.strokeColor = NSColor.controlAccentColor.withAlphaComponent(active ? 0.95 : 0.65).cgColor
    }
}
