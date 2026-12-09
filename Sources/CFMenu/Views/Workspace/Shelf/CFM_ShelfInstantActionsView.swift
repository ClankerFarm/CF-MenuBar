// SPDX-License-Identifier: PolyForm-Strict-1.0.0
// Copyright (c) 2026 ClankerFarm

import AppKit
import SwiftUI

final class ShelfInstantActionsPanel: NSPanel {
    private weak var session: ShelfSession?
    private weak var parentController: ShelfWindowController?
    private(set) var isDropTargeted = false

    private let stackView = NSStackView()
    private var currentActions: [ShelfActionID] = []

    init(session: ShelfSession, parentController: ShelfWindowController) {
        self.session = session
        self.parentController = parentController
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 52),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating + 1
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let blur = NSVisualEffectView()
        blur.material = .popover
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 16
        blur.layer?.masksToBounds = true
        blur.layer?.borderWidth = 0.75
        blur.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor

        stackView.orientation = .horizontal
        stackView.alignment = .centerY
        stackView.spacing = 6
        stackView.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
        stackView.translatesAutoresizingMaskIntoConstraints = false

        blur.addSubview(stackView)
        NSLayoutConstraint.activate([
            stackView.leadingAnchor.constraint(equalTo: blur.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: blur.trailingAnchor),
            stackView.topAnchor.constraint(equalTo: blur.topAnchor),
            stackView.bottomAnchor.constraint(equalTo: blur.bottomAnchor)
        ])
        contentView = blur
    }

    func show(actions: [ShelfActionID], below shelfFrame: NSRect) {
        if actions != currentActions {
            currentActions = actions
            rebuildPills(actions)
        }
        let pillWidth = CGFloat(actions.count) * 44 + CGFloat(max(0, actions.count - 1)) * 6 + 16
        let size = NSSize(width: max(140, pillWidth), height: 52)
        let screen = parentController?.panel.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var x = shelfFrame.midX - size.width / 2
        x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        var y = shelfFrame.minY - size.height - 8
        if y < visible.minY + 8 {
            y = shelfFrame.maxY + 8
        }

        setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
        orderFrontRegardless()
    }

    private func rebuildPills(_ actions: [ShelfActionID]) {
        stackView.arrangedSubviews.forEach {
            stackView.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        for action in actions {
            let pill = ShelfInstantActionPillView(actionID: action) { [weak self] targeted in
                self?.isDropTargeted = targeted
                if !targeted {
                    self?.parentController?.hideInstantActionsDelayed()
                }
            } onDrop: { [weak self] sender, actionID in
                guard let self, let session = self.session else { return false }
                let accepted = ShelfService.shared.acceptDrop(sender.draggingPasteboard, into: session)
                if accepted {
                    ShelfService.shared.performAction(actionID, on: session, isInstantAction: true)
                }
                self.isDropTargeted = false
                self.orderOut(nil)
                return accepted
            }
            stackView.addArrangedSubview(pill)
        }
    }
}

private final class ShelfInstantActionPillView: NSView {
    let actionID: ShelfActionID
    private let onHoverChanged: (Bool) -> Void
    private let onDrop: (NSDraggingInfo, ShelfActionID) -> Bool

    private let iconView = NSImageView()
    private var isHovered = false {
        didSet { updateAppearance() }
    }

    init(
        actionID: ShelfActionID,
        onHoverChanged: @escaping (Bool) -> Void,
        onDrop: @escaping (NSDraggingInfo, ShelfActionID) -> Bool
    ) {
        self.actionID = actionID
        self.onHoverChanged = onHoverChanged
        self.onDrop = onDrop
        super.init(frame: NSRect(x: 0, y: 0, width: 44, height: 40))

        wantsLayer = true
        layer?.cornerRadius = 11
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 44),
            heightAnchor.constraint(equalToConstant: 40)
        ])

        iconView.image = NSImage(systemSymbolName: actionID.systemImage, accessibilityDescription: actionID.title)
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        iconView.contentTintColor = .labelColor
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)
        NSLayoutConstraint.activate([
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        toolTip = actionID.title
        registerForDraggedTypes(ShelfService.tileDropTypes)
        updateAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func updateAppearance() {
        layer?.backgroundColor = isHovered
            ? NSColor.controlAccentColor.withAlphaComponent(0.32).cgColor
            : NSColor.labelColor.withAlphaComponent(0.08).cgColor
        iconView.contentTintColor = isHovered ? .controlAccentColor : .labelColor
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard ShelfService.shared.canAcceptPasteboard(sender.draggingPasteboard) else { return [] }
        isHovered = true
        onHoverChanged(true)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        isHovered = false
        onHoverChanged(false)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isHovered = false
        return onDrop(sender, actionID)
    }
}
