// SPDX-License-Identifier: PolyForm-Strict-1.0.0
// Copyright (c) 2026 ClankerFarm

import AppKit
import ApplicationServices
import Combine
import CoreGraphics
import QuartzCore

/// Smooths mouse wheel scrolling using target-buffer interpolation, a 1-frame
/// peak-smoothing filter, optional refresh-rate normalization, and direct
/// `postToPid` delivery. Trackpads, Magic Mouse, and momentum gestures pass
/// through untouched. Requires Accessibility.
final class SmoothScrollService: ObservableObject {
    static let shared = SmoothScrollService()

    @Published private(set) var isRunning = false

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var leftMouseTap: CFMachPort?
    private var leftMouseRunLoopSource: CFRunLoopSource?
    private var displayLink: CADisplayLink?
    private var frameTimer: Timer?
    private var schedulerDisplayID: CGDirectDisplayID?
    private var screenObserver: NSObjectProtocol?
    private var sleepObserver: NSObjectProtocol?

    private var engine = SmoothScrollSupport.Engine()
    private var targetEvent: CGEvent?
    private var targetPID: pid_t = 0
    private var targetBundleID: String?
    private var lastFrameTimestamp: TimeInterval?

    private var currentSimulateTrackpad = false
    private var currentNormalizeTiming = false
    private var currentShifting = false
    private var currentFlags: CGEventFlags = []

    private static let ownProcessID = Int64(getpid())
    private static let logitechDaemonBundleID = "com.logitech.manager.daemon"
    private static let chromeBundleID = "com.google.Chrome"

    private var tapCreationRetryUsed = false
    private var tapCreationRetryWork: DispatchWorkItem?
    private var cachedTargetPID: pid_t = 0
    private var cachedTargetBundleID: String?

    private init() {
        SessionActivity.shared.onChange { [weak self] _ in
            self?.syncWithPreferences()
        }
    }

    func syncWithPreferences() {
        let wanted = AppFeature.smoothScroll.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.smoothScrollEnabled)
        if SessionActivitySupport.tapShouldRun(
            featureWanted: wanted,
            accessibilityGranted: AXIsProcessTrusted(),
            sessionIsActive: SessionActivity.shared.isActive
        ) {
            start()
        } else {
            stop()
        }
    }

    func suspend() { stop() }

    // MARK: - Tap Lifecycle

    private func start() {
        ScrollWheelHIDStage.shared.setWatching(true, for: .smoothScroll)
        guard tap == nil else {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            if let leftMouseTap { CGEvent.tapEnable(tap: leftMouseTap, enable: true) }
            installScreenObserver()
            installSleepObserver()
            MouseAppExceptions.shared.setSourceTracking(true, for: .smoothScroll)
            isRunning = true
            return
        }

        MouseAppExceptions.shared.setSourceTracking(true, for: .smoothScroll)
        guard let tap = CGEvent.tapCreate(
            tap: ScrollWheelSupport.tapLocation,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(1 << CGEventType.scrollWheel.rawValue),
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let service = Unmanaged<SmoothScrollService>.fromOpaque(userInfo).takeUnretainedValue()
                return service.handle(type: type, event: event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            MouseAppExceptions.shared.setSourceTracking(false, for: .smoothScroll)
            ScrollWheelHIDStage.shared.setWatching(false, for: .smoothScroll)
            isRunning = false
            guard !tapCreationRetryUsed else { return }
            tapCreationRetryUsed = true
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.tapCreationRetryWork = nil
                self.syncWithPreferences()
            }
            tapCreationRetryWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
            return
        }

        tapCreationRetryUsed = false
        tapCreationRetryWork?.cancel()
        tapCreationRetryWork = nil
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        _ = ScrollInverter.shared
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        installLeftMouseTap()
        installScreenObserver()
        installSleepObserver()
        isRunning = true
    }

    private func installLeftMouseTap() {
        guard leftMouseTap == nil else { return }
        guard let mouseTap = CGEvent.tapCreate(
            tap: ScrollWheelSupport.tapLocation,
            place: .tailAppendEventTap,
            options: .listenOnly,
            eventsOfInterest: CGEventMask(1 << CGEventType.leftMouseDown.rawValue),
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let service = Unmanaged<SmoothScrollService>.fromOpaque(userInfo).takeUnretainedValue()
                if type == .leftMouseDown {
                    service.stopGlide(requestedPhase: .trackingEnd)
                } else if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let port = service.leftMouseTap {
                        CGEvent.tapEnable(tap: port, enable: true)
                    }
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return }

        leftMouseTap = mouseTap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, mouseTap, 0)
        leftMouseRunLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: mouseTap, enable: true)
    }

    private func stop() {
        tapCreationRetryWork?.cancel()
        tapCreationRetryWork = nil
        tapCreationRetryUsed = false
        MouseAppExceptions.shared.setSourceTracking(false, for: .smoothScroll)
        ScrollWheelHIDStage.shared.setWatching(false, for: .smoothScroll)
        removeScreenObserver()
        removeSleepObserver()

        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        runLoopSource = nil

        if let leftMouseTap { CGEvent.tapEnable(tap: leftMouseTap, enable: false) }
        if let leftMouseRunLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), leftMouseRunLoopSource, .commonModes) }
        if let leftMouseTap { CFMachPortInvalidate(leftMouseTap) }
        leftMouseTap = nil
        leftMouseRunLoopSource = nil

        stopGlide(requestedPhase: .trackingEnd)
        isRunning = false
    }

    // MARK: - Event Tap Callback

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            stopGlide(requestedPhase: .trackingEnd)
            let wanted = AppFeature.smoothScroll.isAvailable
                && UserDefaults.standard.bool(forKey: DefaultsKey.smoothScrollEnabled)
            let shouldRearm = SessionActivitySupport.tapShouldRun(
                featureWanted: wanted,
                accessibilityGranted: AXIsProcessTrusted(),
                sessionIsActive: SessionActivity.shared.isActive
            )
            if shouldRearm, let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
                if let leftMouseTap { CGEvent.tapEnable(tap: leftMouseTap, enable: true) }
            } else {
                DispatchQueue.main.async { [weak self] in
                    self?.stop()
                    self?.syncWithPreferences()
                }
            }
            return Unmanaged.passUnretained(event)
        }
        guard type == .scrollWheel else { return Unmanaged.passUnretained(event) }

        // Remote desktop continuous events already smoothed by host.
        guard ScrollWheelHIDStage.shared.passed(event) else {
            return Unmanaged.passUnretained(event)
        }
        if AppSwitcher.shared.scrollNavigationActive {
            stopGlide(requestedPhase: .trackingEnd)
            return Unmanaged.passUnretained(event)
        }

        // Skip our own synthetic frames.
        let sourceProcessID = event.getIntegerValueField(.eventSourceUnixProcessID)
        guard event.getIntegerValueField(.eventSourceUserData) != ScrollWheelSupport.syntheticTag,
              sourceProcessID != Self.ownProcessID else {
            return Unmanaged.passUnretained(event)
        }

        if ScreenshotSelectionController.steppedLoupeNeedsRawWheel(
            optionPressed: event.flags.contains(.maskAlternate)
        ) {
            stopGlide(requestedPhase: .trackingEnd)
            return Unmanaged.passUnretained(event)
        }

        // Trackpad / Magic Mouse detection (phases or scrollCount != 0),
        // unless emitted by Logitech Options daemon.
        let scrollPhase = event.getDoubleValueField(.scrollWheelEventScrollPhase)
        let momentumPhase = event.getDoubleValueField(.scrollWheelEventMomentumPhase)
        let scrollCount = event.getDoubleValueField(.scrollWheelEventScrollCount)
        if scrollPhase != 0.0 || momentumPhase != 0.0 || scrollCount != 0.0 {
            if !isLogitechDaemon(processID: sourceProcessID) {
                stopGlide(requestedPhase: .trackingEnd)
                return Unmanaged.passUnretained(event)
            }
        }

        // Per-app exception list.
        let exceptions = MouseAppExceptions.shared
        guard !exceptions.excludesPointerTarget(
            .smoothScroll,
            at: event.location,
            sourceProcessID: sourceProcessID
        ) else {
            stopGlide(requestedPhase: .trackingEnd)
            return Unmanaged.passUnretained(event)
        }

        let defaults = UserDefaults.standard
        let direction = ScrollDirectionPreferences(defaults: defaults)
        let scrollTargetExcluded = exceptions.excludesPointerTarget(
            .scrollDirection,
            at: event.location,
            sourceProcessID: sourceProcessID
        )
        if !scrollTargetExcluded, direction.zoom.action(for: event) != nil {
            stopGlide(requestedPhase: .trackingEnd)
            if ScrollInverter.shared.consumeZoom(event, direction: direction) { return nil }
            if !ScrollWheelTarget.shared.contains(event.location) {
                return Unmanaged.passUnretained(event)
            }
        }

        // Ensure valid target process and window (skip our own panels except active loupe).
        guard let pid = pid_t(exactly: event.getIntegerValueField(.eventTargetUnixProcessID)),
              pid > 0,
              let template = event.copy(),
              let windowNumber = NSEvent(cgEvent: template)?.windowNumber, windowNumber > 0,
              Int64(pid) != Self.ownProcessID || ScreenshotSelectionController.isActiveLoupeWindow(windowNumber) else {
            stopGlide(requestedPhase: .trackingEnd)
            return Unmanaged.passUnretained(event)
        }

        // Read modifier hotkeys.
        let dashModifier = ScrollModifierKey(
            storageValue: defaults.string(forKey: DefaultsKey.smoothScrollDashModifier) ?? ScrollModifierKey.option.rawValue
        )
        let toggleModifier = ScrollModifierKey(
            storageValue: defaults.string(forKey: DefaultsKey.smoothScrollToggleModifier) ?? ScrollModifierKey.shift.rawValue
        )
        let blockModifier = ScrollModifierKey(
            storageValue: defaults.string(forKey: DefaultsKey.smoothScrollBlockModifier) ?? ScrollModifierKey.command.rawValue
        )

        // Block key temporarily disables smooth scrolling so raw wheel passes through.
        if blockModifier.isPressed(in: event.flags) {
            stopGlide(requestedPhase: .trackingEnd)
            return Unmanaged.passUnretained(event)
        }

        let wheelTapRunning = ScrollInverter.shared.isRunning
        let adjustDirectionHere = wheelTapRunning && !scrollTargetExcluded
        let horizontalModifier = adjustDirectionHere ? direction.horizontalModifier : nil
        let speedPrefs = ScrollSpeedPreferences(defaults: defaults)
        let speedKey = wheelTapRunning ? speedPrefs.matchingModifier(
            for: event,
            horizontalModifier: horizontalModifier,
            isExcepted: exceptions.excludesPointerTarget(.scrollSpeed, at: event.location, sourceProcessID: sourceProcessID),
            targetsOwnWindow: ScrollWheelTarget.shared.contains(event.location)
        ) : nil

        let toggleShiftActive = toggleModifier.isPressed(in: event.flags)
        let redirectedByDirection: Bool
        if let modifier = horizontalModifier {
            redirectedByDirection = ScrollWheelSupport.redirectVerticalScroll(
                event,
                modifier: modifier,
                targetsOwnWindow: ScrollWheelTarget.shared.contains(event.location)
            )
        } else {
            redirectedByDirection = false
        }
        let shifting = toggleShiftActive || redirectedByDirection

        // Extract axis deltas with exact priority: PointDelta -> FixedPtDelta -> Delta.
        var rawY = extractAxisValue(event: event, axis: 1)
        var rawX = extractAxisValue(event: event, axis: 2)
        let hasY = rawY != 0.0
        let hasX = rawX != 0.0
        guard hasY || hasX else {
            return Unmanaged.passUnretained(event)
        }

        // Direction inversion (if ScrollInverter is running and not excluded).
        let invertVertical = adjustDirectionHere && direction.invertVertical
        let invertHorizontal = adjustDirectionHere && direction.invertHorizontal
        let willShiftVerticalToHorizontal = shifting && hasY && !hasX
        let reverseY = hasY && (willShiftVerticalToHorizontal ? invertHorizontal : invertVertical)
        let reverseX = hasX && invertHorizontal
        if reverseY {
            rawY = -rawY
            negateFields(on: event, axis: 1)
        }
        if reverseX {
            rawX = -rawX
            negateFields(on: event, axis: 2)
        }

        // Smooth axis preferences.
        let smoothVertical = defaults.object(forKey: DefaultsKey.smoothScrollVertical) as? Bool ?? true
        let smoothHorizontal = defaults.object(forKey: DefaultsKey.smoothScrollHorizontal) as? Bool ?? true
        let verticalPreference = willShiftVerticalToHorizontal ? smoothHorizontal : smoothVertical
        let shouldSmoothY = hasY && verticalPreference
        let shouldSmoothX = hasX && smoothHorizontal

        let step = SmoothScrollSupport.sanitizedStep(
            defaults.object(forKey: DefaultsKey.smoothScrollStepDistance) as? Double ?? SmoothScrollSupport.defaultStep
        )
        let speed = SmoothScrollSupport.sanitizedSpeed(
            defaults.object(forKey: DefaultsKey.smoothScrollSpeed) as? Double ?? SmoothScrollSupport.defaultSpeed
        )
        let duration = SmoothScrollSupport.sanitizedDuration(
            defaults.object(forKey: DefaultsKey.smoothScrollDuration) as? Double ?? SmoothScrollSupport.defaultDuration
        )

        let smoothedY = shouldSmoothY ? SmoothScrollSupport.normalizeAxis(rawY, minimumStep: step) : 0.0
        let smoothedX = shouldSmoothX ? SmoothScrollSupport.normalizeAxis(rawX, minimumStep: step) : 0.0

        let needsPassthrough = (hasY && !shouldSmoothY) || (hasX && !shouldSmoothX)
        let shouldSmoothAny = smoothedY != 0.0 || smoothedX != 0.0

        if shouldSmoothAny {
            // Update target metadata.
            if targetPID != pid {
                targetPID = pid
                targetBundleID = bundleIdentifier(for: pid)
            }
            targetEvent = template

            var glideFlags = event.flags
            if let dashFlag = dashModifier.flag { glideFlags.remove(dashFlag) }
            if let toggleFlag = toggleModifier.flag { glideFlags.remove(toggleFlag) }
            if let speedKey { glideFlags.remove(speedKey.flag) }
            currentFlags = glideFlags
            currentShifting = shifting
            currentSimulateTrackpad = defaults.bool(forKey: DefaultsKey.smoothScrollSimulateTrackpad)
            currentNormalizeTiming = defaults.bool(forKey: DefaultsKey.smoothScrollNormalizeTiming)

            let dashActive = dashModifier.isPressed(in: event.flags)
            let speedScale = speedKey == nil ? 1.0 : Double(speedPrefs.multiplier)
            let amplification = (dashActive ? SmoothScrollSupport.dashAmplification : 1.0) * speedScale

            let immediatePhases = engine.update(
                y: smoothedY,
                x: smoothedX,
                speed: speed,
                amplification: amplification,
                duration: duration,
                now: ProcessInfo.processInfo.systemUptime
            )
            for item in immediatePhases where currentSimulateTrackpad {
                postFrame(
                    delta: (0, 0),
                    phaseOverride: item.phase.values
                )
            }
            startGlideIfNeeded()
        }

        if needsPassthrough {
            if shouldSmoothY { clearFields(on: event, axis: 1) }
            if shouldSmoothX { clearFields(on: event, axis: 2) }
            return Unmanaged.passUnretained(event)
        }

        return shouldSmoothAny ? nil : Unmanaged.passUnretained(event)
    }

    // MARK: - Field Helpers

    private func extractAxisValue(event: CGEvent, axis: Int) -> Double {
        let ptField: CGEventField = axis == 1 ? .scrollWheelEventPointDeltaAxis1 : .scrollWheelEventPointDeltaAxis2
        let fixPtField: CGEventField = axis == 1 ? .scrollWheelEventFixedPtDeltaAxis1 : .scrollWheelEventFixedPtDeltaAxis2
        let lineField: CGEventField = axis == 1 ? .scrollWheelEventDeltaAxis1 : .scrollWheelEventDeltaAxis2

        let pt = event.getDoubleValueField(ptField)
        if pt != 0.0 { return pt }
        let fixPt = event.getDoubleValueField(fixPtField)
        if fixPt != 0.0 { return fixPt }
        let line = event.getIntegerValueField(lineField)
        if line != 0 { return Double(line) }
        return 0.0
    }

    private func negateFields(on event: CGEvent, axis: Int) {
        let lineField: CGEventField = axis == 1 ? .scrollWheelEventDeltaAxis1 : .scrollWheelEventDeltaAxis2
        let ptField: CGEventField = axis == 1 ? .scrollWheelEventPointDeltaAxis1 : .scrollWheelEventPointDeltaAxis2
        let fixPtField: CGEventField = axis == 1 ? .scrollWheelEventFixedPtDeltaAxis1 : .scrollWheelEventFixedPtDeltaAxis2
        event.setIntegerValueField(lineField, value: -event.getIntegerValueField(lineField))
        event.setDoubleValueField(ptField, value: -event.getDoubleValueField(ptField))
        event.setDoubleValueField(fixPtField, value: -event.getDoubleValueField(fixPtField))
    }

    private func clearFields(on event: CGEvent, axis: Int) {
        let lineField: CGEventField = axis == 1 ? .scrollWheelEventDeltaAxis1 : .scrollWheelEventDeltaAxis2
        let ptField: CGEventField = axis == 1 ? .scrollWheelEventPointDeltaAxis1 : .scrollWheelEventPointDeltaAxis2
        let fixPtField: CGEventField = axis == 1 ? .scrollWheelEventFixedPtDeltaAxis1 : .scrollWheelEventFixedPtDeltaAxis2
        event.setIntegerValueField(lineField, value: 0)
        event.setDoubleValueField(ptField, value: 0.0)
        event.setDoubleValueField(fixPtField, value: 0.0)
    }

    private func isLogitechDaemon(processID: Int64) -> Bool {
        guard processID > 0 else { return false }
        return NSRunningApplication(processIdentifier: pid_t(processID))?.bundleIdentifier == Self.logitechDaemonBundleID
    }

    private func bundleIdentifier(for pid: pid_t) -> String? {
        if cachedTargetPID == pid { return cachedTargetBundleID }
        cachedTargetPID = pid
        cachedTargetBundleID = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        return cachedTargetBundleID
    }

    // MARK: - Glide Frame Clock

    private func startGlideIfNeeded() {
        let screen = NSScreen.withMouse
        var displayID: CGDirectDisplayID?
        if let candidate = screen?.displayID, candidate != 0 {
            displayID = candidate
        }
        if displayLink != nil, displayID == schedulerDisplayID { return }
        if frameTimer != nil, displayID == nil { return }

        stopFrameScheduler()
        if let screen, let displayID {
            let link = screen.displayLink(target: self, selector: #selector(displayLinkDidFire(_:)))
            displayLink = link
            schedulerDisplayID = displayID
            link.add(to: .main, forMode: .common)
            return
        }

        lastFrameTimestamp = ProcessInfo.processInfo.systemUptime - SmoothScrollSupport.frameInterval
        let timer = Timer(timeInterval: SmoothScrollSupport.frameInterval, repeats: true) { [weak self] _ in
            self?.emitTimerFrame()
        }
        RunLoop.main.add(timer, forMode: .common)
        frameTimer = timer
        emitTimerFrame()
    }

    private func stopGlide(requestedPhase: SmoothScrollSupport.Phase) {
        stopFrameScheduler()
        if let finalPhase = engine.finishStop(requestedPhase: requestedPhase) {
            if currentSimulateTrackpad {
                postFrame(delta: (0, 0), phaseOverride: finalPhase.values)
            } else if targetBundleID == Self.chromeBundleID {
                postFrame(delta: (0, 0), phaseOverride: SmoothScrollSupport.Phase.trackingEnd.values)
            }
        }
        engine.reset()
        targetEvent = nil
        targetPID = 0
        targetBundleID = nil
    }

    private func stopFrameScheduler() {
        displayLink?.invalidate()
        displayLink = nil
        frameTimer?.invalidate()
        frameTimer = nil
        schedulerDisplayID = nil
        lastFrameTimestamp = nil
    }

    @objc private func displayLinkDidFire(_ sender: CADisplayLink) {
        guard let displayLink, sender === displayLink else { return }
        let firstElapsed = sender.duration > 0 ? sender.duration : SmoothScrollSupport.frameInterval
        emitFrame(at: sender.timestamp, firstElapsed: firstElapsed)
    }

    private func emitTimerFrame() {
        emitFrame(
            at: ProcessInfo.processInfo.systemUptime,
            firstElapsed: SmoothScrollSupport.frameInterval
        )
    }

    private func emitFrame(at timestamp: TimeInterval, firstElapsed: TimeInterval) {
        let elapsed: TimeInterval
        if let lastFrameTimestamp {
            elapsed = timestamp - lastFrameTimestamp
        } else {
            elapsed = firstElapsed
        }
        lastFrameTimestamp = timestamp

        let now = ProcessInfo.processInfo.systemUptime
        let outcome = engine.step(
            interval: elapsed,
            now: now,
            shifting: currentShifting,
            normalizeTiming: currentNormalizeTiming,
            quantizePID: targetPID > 0 ? targetPID : nil
        )

        for action in outcome.phaseActions where currentSimulateTrackpad {
            postFrame(delta: (0, 0), phaseOverride: action.phase.values)
        }

        if let delta = outcome.emittedDelta, delta.y != 0 || delta.x != 0 {
            postFrame(delta: delta, phaseOverride: nil)
        }

        if let stopPhase = outcome.stopPhase {
            stopGlide(requestedPhase: stopPhase)
        }
    }

    private func postFrame(delta: (y: Double, x: Double), phaseOverride: (scroll: Double, momentum: Double)?) {
        guard targetPID > 0, let event = targetEvent?.copy() else {
            engine.didDeliverFrame()
            return
        }
        if let override = phaseOverride {
            event.setDoubleValueField(.scrollWheelEventScrollPhase, value: override.scroll)
            event.setDoubleValueField(.scrollWheelEventMomentumPhase, value: override.momentum)
        } else if currentSimulateTrackpad {
            let phaseValues = engine.phaseMachine.phase.values
            event.setDoubleValueField(.scrollWheelEventScrollPhase, value: phaseValues.scroll)
            event.setDoubleValueField(.scrollWheelEventMomentumPhase, value: phaseValues.momentum)
        } else {
            event.setDoubleValueField(.scrollWheelEventScrollPhase, value: 0.0)
            event.setDoubleValueField(.scrollWheelEventMomentumPhase, value: 0.0)
        }
        event.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: delta.y)
        event.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: delta.x)
        event.setDoubleValueField(.scrollWheelEventIsContinuous, value: 1.0)
        event.setIntegerValueField(.eventSourceUserData, value: ScrollWheelSupport.syntheticTag)
        event.setIntegerValueField(.eventSourceUnixProcessID, value: Self.ownProcessID)
        event.flags = currentFlags
        event.postToPid(targetPID)
        engine.didDeliverFrame()
    }

    // MARK: - Observers

    private func installScreenObserver() {
        guard screenObserver == nil else { return }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard self?.engine.isActive == true else { return }
            self?.startGlideIfNeeded()
        }
    }

    private func removeScreenObserver() {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
        screenObserver = nil
    }

    private func installSleepObserver() {
        guard sleepObserver == nil else { return }
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.stopGlide(requestedPhase: .trackingEnd)
        }
    }

    private func removeSleepObserver() {
        if let sleepObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver)
        }
        sleepObserver = nil
    }
}
