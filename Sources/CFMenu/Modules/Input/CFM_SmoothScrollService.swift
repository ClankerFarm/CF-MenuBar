// SPDX-License-Identifier: PolyForm-Strict-1.0.0
// Copyright (c) 2026 ClankerFarm

import AppKit
import ApplicationServices
import Combine
import CoreGraphics
import Foundation

final class SmoothScrollService: ObservableObject {
    static let shared = SmoothScrollService()

    @Published private(set) var isRunning = false

    private let posterEngine = ScrollPosterEngine.shared
    private let profileStore = ScrollProfileStore.shared

    private var scrollTap: CFMachPort?
    private var scrollRunLoopSource: CFRunLoopSource?
    private var hotkeyTap: CFMachPort?
    private var hotkeyRunLoopSource: CFRunLoopSource?
    private var mouseDownTap: CFMachPort?
    private var mouseDownRunLoopSource: CFRunLoopSource?

    private var keeperTimer: DispatchSourceTimer?
    private var restartTimestamps: [TimeInterval] = []

    private var screenObserver: NSObjectProtocol?
    private var sleepObserver: NSObjectProtocol?
    private var resignObserver: NSObjectProtocol?
    private var activateObserver: NSObjectProtocol?
    private var terminateObserver: NSObjectProtocol?

    private static let ownPID = ProcessInfo.processInfo.processIdentifier

    private let appCacheLock = NSLock()
    private var appInfoCache: [pid_t: CachedAppInfo] = [:]
    private var activeProfile = ScrollProfile.default

    private struct CachedAppInfo {
        let bundleID: String
        let executableName: String
        let bundlePath: String?
        let executablePath: String?
    }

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

    func suspend() {
        stop()
    }

    // MARK: - Lifecycle

    private func start() {
        ScrollWheelHIDStage.shared.setWatching(true, for: .smoothScroll)

        if scrollTap != nil {
            enableAllTaps()
            installObservers()
            startKeeperTimer()
            posterEngine.create()
            posterEngine.startKeeper()
            isRunning = true
            return
        }

        let scrollMask = CGEventMask(1 << CGEventType.scrollWheel.rawValue)
        guard let createdScrollTap = CGEvent.tapCreate(
            tap: ScrollWheelSupport.tapLocation,
            place: .tailAppendEventTap,
            options: .defaultTap,
            eventsOfInterest: scrollMask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let service = Unmanaged<SmoothScrollService>.fromOpaque(userInfo).takeUnretainedValue()
                return service.handleScroll(type: type, event: event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            ScrollWheelHIDStage.shared.setWatching(false, for: .smoothScroll)
            isRunning = false
            return
        }

        scrollTap = createdScrollTap
        let scrollSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, createdScrollTap, 0)
        scrollRunLoopSource = scrollSource
        CFRunLoopAddSource(CFRunLoopGetMain(), scrollSource, .commonModes)
        CGEvent.tapEnable(tap: createdScrollTap, enable: true)

        let hotkeyMask = CGEventMask(1 << CGEventType.flagsChanged.rawValue)
        if let createdHotkeyTap = CGEvent.tapCreate(
            tap: ScrollWheelSupport.tapLocation,
            place: .tailAppendEventTap,
            options: .listenOnly,
            eventsOfInterest: hotkeyMask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let service = Unmanaged<SmoothScrollService>.fromOpaque(userInfo).takeUnretainedValue()
                return service.handleHotkey(type: type, event: event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) {
            hotkeyTap = createdHotkeyTap
            let hotkeySource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, createdHotkeyTap, 0)
            hotkeyRunLoopSource = hotkeySource
            CFRunLoopAddSource(CFRunLoopGetMain(), hotkeySource, .commonModes)
            CGEvent.tapEnable(tap: createdHotkeyTap, enable: true)
        }

        let mouseMask = CGEventMask(1 << CGEventType.leftMouseDown.rawValue)
        if let createdMouseTap = CGEvent.tapCreate(
            tap: ScrollWheelSupport.tapLocation,
            place: .tailAppendEventTap,
            options: .listenOnly,
            eventsOfInterest: mouseMask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let service = Unmanaged<SmoothScrollService>.fromOpaque(userInfo).takeUnretainedValue()
                return service.handleMouseDown(type: type, event: event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) {
            mouseDownTap = createdMouseTap
            let mouseSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, createdMouseTap, 0)
            mouseDownRunLoopSource = mouseSource
            CFRunLoopAddSource(CFRunLoopGetMain(), mouseSource, .commonModes)
            CGEvent.tapEnable(tap: createdMouseTap, enable: true)
        }

        posterEngine.create()
        posterEngine.startKeeper()
        installObservers()
        startKeeperTimer()
        isRunning = true
    }

    private func stop() {
        stopKeeperTimer()
        removeObservers()
        posterEngine.stop()
        posterEngine.stopKeeper()
        posterEngine.updateShifting(enable: false)
        ScrollWheelHIDStage.shared.setWatching(false, for: .smoothScroll)

        teardownTap(&scrollTap, &scrollRunLoopSource)
        teardownTap(&hotkeyTap, &hotkeyRunLoopSource)
        teardownTap(&mouseDownTap, &mouseDownRunLoopSource)

        isRunning = false
    }

    private func teardownTap(_ tap: inout CFMachPort?, _ source: inout CFRunLoopSource?) {
        if let existingTap = tap {
            CGEvent.tapEnable(tap: existingTap, enable: false)
            CFMachPortInvalidate(existingTap)
            tap = nil
        }
        if let existingSource = source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), existingSource, .commonModes)
            source = nil
        }
    }

    private func enableAllTaps() {
        if let scrollTap { CGEvent.tapEnable(tap: scrollTap, enable: true) }
        if let hotkeyTap { CGEvent.tapEnable(tap: hotkeyTap, enable: true) }
        if let mouseDownTap { CGEvent.tapEnable(tap: mouseDownTap, enable: true) }
    }

    // MARK: - Observers & Keeper

    private func installObservers() {
        let center = NotificationCenter.default
        let wsCenter = NSWorkspace.shared.notificationCenter

        if screenObserver == nil {
            screenObserver = center.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.posterEngine.recreateDisplayLink()
            }
        }

        if sleepObserver == nil {
            sleepObserver = wsCenter.addObserver(
                forName: NSWorkspace.willSleepNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.posterEngine.stop()
                self?.posterEngine.updateShifting(enable: false)
            }
        }

        if resignObserver == nil {
            resignObserver = wsCenter.addObserver(
                forName: NSWorkspace.sessionDidResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.stop()
            }
        }

        if activateObserver == nil {
            activateObserver = wsCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.syncFlagsFromSystem()
            }
        }

        if terminateObserver == nil {
            terminateObserver = wsCenter.addObserver(
                forName: NSWorkspace.didTerminateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                    return
                }
                self?.appCacheLock.lock()
                self?.appInfoCache.removeValue(forKey: app.processIdentifier)
                self?.appCacheLock.unlock()
            }
        }
    }

    private func removeObservers() {
        let center = NotificationCenter.default
        let wsCenter = NSWorkspace.shared.notificationCenter

        if let screenObserver { center.removeObserver(screenObserver); self.screenObserver = nil }
        if let sleepObserver { wsCenter.removeObserver(sleepObserver); self.sleepObserver = nil }
        if let resignObserver { wsCenter.removeObserver(resignObserver); self.resignObserver = nil }
        if let activateObserver { wsCenter.removeObserver(activateObserver); self.activateObserver = nil }
        if let terminateObserver { wsCenter.removeObserver(terminateObserver); self.terminateObserver = nil }
    }

    private func startKeeperTimer() {
        stopKeeperTimer()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 1.0, repeating: 1.0, leeway: .milliseconds(200))
        timer.setEventHandler { [weak self] in
            self?.checkTapHealth()
        }
        keeperTimer = timer
        timer.resume()
    }

    private func stopKeeperTimer() {
        keeperTimer?.cancel()
        keeperTimer = nil
    }

    private func checkTapHealth() {
        guard isRunning else { return }
        if let scrollTap, !CGEvent.tapIsEnabled(tap: scrollTap) {
            let now = ProcessInfo.processInfo.systemUptime
            restartTimestamps.removeAll { now - $0 > 60.0 }
            if restartTimestamps.count < 3 {
                restartTimestamps.append(now)
                CGEvent.tapEnable(tap: scrollTap, enable: true)
            } else {
                stop()
            }
        }
        if let hotkeyTap, !CGEvent.tapIsEnabled(tap: hotkeyTap) {
            CGEvent.tapEnable(tap: hotkeyTap, enable: true)
        }
        if let mouseDownTap, !CGEvent.tapIsEnabled(tap: mouseDownTap) {
            CGEvent.tapEnable(tap: mouseDownTap, enable: true)
        }
    }

    private func syncFlagsFromSystem() {
        let flags = CGEventSource.flagsState(.combinedSessionState)
        let toggleActive = activeProfile.toggleKey.isPressed(in: flags)
        posterEngine.updateShifting(enable: toggleActive)
    }

    // MARK: - Event Callbacks

    private func handleHotkey(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let hotkeyTap { CGEvent.tapEnable(tap: hotkeyTap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type == .flagsChanged else { return Unmanaged.passUnretained(event) }
        let toggleActive = activeProfile.toggleKey.isPressed(in: event.flags)
        posterEngine.updateShifting(enable: toggleActive)
        return Unmanaged.passUnretained(event)
    }

    private func handleMouseDown(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let mouseDownTap { CGEvent.tapEnable(tap: mouseDownTap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type == .leftMouseDown else { return Unmanaged.passUnretained(event) }
        posterEngine.stop()
        return Unmanaged.passUnretained(event)
    }

    private func handleScroll(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            posterEngine.stop(.trackingEnd)
            if let scrollTap { CGEvent.tapEnable(tap: scrollTap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type == .scrollWheel else { return Unmanaged.passUnretained(event) }

        if event.getIntegerValueField(.eventSourceUserData) == ScrollWheelSupport.syntheticTag {
            return Unmanaged.passUnretained(event)
        }
        let sourcePID = pid_t(event.getIntegerValueField(.eventSourceUnixProcessID))
        if sourcePID == Self.ownPID {
            return Unmanaged.passUnretained(event)
        }

        if AppSwitcher.shared.scrollNavigationActive {
            return Unmanaged.passUnretained(event)
        }

        let scrollEvent = ScrollEventData(with: event)
        let hasVerticalDelta = scrollEvent.Y.valid && scrollEvent.Y.usableValue != 0.0
        let hasHorizontalDelta = scrollEvent.X.valid && scrollEvent.X.usableValue != 0.0

        let logitechPID = NSRunningApplication
            .runningApplications(withBundleIdentifier: "com.logitech.manager.daemon")
            .first?.processIdentifier
        if scrollEvent.isTrackpad(logitechDaemonPID: logitechPID) {
            return Unmanaged.passUnretained(event)
        }

        if isRemoteSmoothedEvent(event, sourcePID: sourcePID) {
            return Unmanaged.passUnretained(event)
        }

        let targetPID = pid_t(event.getIntegerValueField(.eventTargetUnixProcessID))
        if targetPID <= 1 {
            return Unmanaged.passUnretained(event)
        }
        if targetPID == Self.ownPID {
            let nsEvent = NSEvent(cgEvent: event)
            let windowNumber = nsEvent?.windowNumber ?? 0
            if !ScreenshotSelectionController.isActiveLoupeWindow(windowNumber) {
                return Unmanaged.passUnretained(event)
            }
            if ScreenshotSelectionController.steppedLoupeNeedsRawWheel(optionPressed: event.flags.contains(.maskAlternate)) {
                return Unmanaged.passUnretained(event)
            }
        }

        let targetInfo = lookupAppInfo(pid: targetPID)
        let (profile, isCustom) = profileStore.resolveEffectiveProfile(
            bundlePath: targetInfo?.bundlePath,
            executablePath: targetInfo?.executablePath
        )
        activeProfile = profile

        let flags = event.flags
        let blockActive = profile.blockKey.isPressed(in: flags)
        let toggleActive = profile.toggleKey.isPressed(in: flags)
        let dashActive = profile.dashKey.isPressed(in: flags)
        posterEngine.updateShifting(enable: toggleActive)

        var enableSmooth = !blockActive
        var enableSmoothVertical = enableSmooth && profile.smoothVertical
        var enableSmoothHorizontal = enableSmooth && profile.smoothHorizontal

        if targetInfo?.bundleID == "com.apple.dock" {
            enableSmooth = false
            enableSmoothVertical = false
            enableSmoothHorizontal = false
        }

        let effectiveReverseVertical = isCustom
            ? profile.reverseVertical
            : (UserDefaults.standard.bool(forKey: DefaultsKey.scrollInverterEnabled) || profile.reverseVertical)
        let effectiveReverseHorizontal = isCustom
            ? profile.reverseHorizontal
            : (UserDefaults.standard.bool(forKey: DefaultsKey.scrollInverterHorizontalEnabled) || profile.reverseHorizontal)

        let willShiftVerticalToHorizontal = toggleActive && hasVerticalDelta && !hasHorizontalDelta
        let verticalReversePreference = willShiftVerticalToHorizontal ? effectiveReverseHorizontal : effectiveReverseVertical
        let reversedVertical = hasVerticalDelta && verticalReversePreference
        let reversedHorizontal = hasHorizontalDelta && effectiveReverseHorizontal

        if reversedVertical {
            scrollEvent.reverseY()
        }
        if reversedHorizontal {
            scrollEvent.reverseX()
        }

        let verticalPreference = willShiftVerticalToHorizontal ? enableSmoothHorizontal : enableSmoothVertical
        var shouldSmoothVertical = hasVerticalDelta && verticalPreference
        var shouldSmoothHorizontal = hasHorizontalDelta && enableSmoothHorizontal

        if !enableSmooth {
            shouldSmoothVertical = false
            shouldSmoothHorizontal = false
        }

        let step = profile.step
        var smoothedY = 0.0
        var smoothedX = 0.0

        if shouldSmoothVertical {
            if scrollEvent.Y.usableValue.magnitude < step {
                scrollEvent.normalizeY(step)
            }
            smoothedY = scrollEvent.Y.usableValue
        }
        if shouldSmoothHorizontal {
            if scrollEvent.X.usableValue.magnitude < step {
                scrollEvent.normalizeX(step)
            }
            smoothedX = scrollEvent.X.usableValue
        }

        let needVerticalPassthrough = hasVerticalDelta && !shouldSmoothVertical
        let needHorizontalPassthrough = hasHorizontalDelta && !shouldSmoothHorizontal
        let needsPassthrough = needVerticalPassthrough || needHorizontalPassthrough
        let shouldSmoothAny = (smoothedY != 0.0) || (smoothedX != 0.0)

        if shouldSmoothAny {
            posterEngine.update(
                event: event,
                duration: ScrollPosterEngine.durationTransition(profile.duration),
                y: smoothedY,
                x: smoothedX,
                speed: profile.speed,
                amplification: dashActive ? profile.dashAmplification : 1.0,
                targetPID: targetPID,
                targetBundleID: targetInfo?.bundleID ?? "",
                simTrackpad: profile.simulateTrackpad,
                normalizeTiming: profileStore.normalizeTiming
            ).tryStart()
        }

        if needsPassthrough {
            if shouldSmoothVertical {
                scrollEvent.clearY()
            }
            if shouldSmoothHorizontal {
                scrollEvent.clearX()
            }
            return Unmanaged.passUnretained(event)
        }

        if shouldSmoothAny && posterEngine.isAvailable {
            return nil
        }
        return Unmanaged.passUnretained(event)
    }

    private func isRemoteSmoothedEvent(_ event: CGEvent, sourcePID: pid_t) -> Bool {
        guard sourcePID > 0,
              event.getDoubleValueField(.scrollWheelEventIsContinuous) == 1.0,
              let info = lookupAppInfo(pid: sourcePID) else {
            return false
        }
        let remoteNames = ["screensharingd", "ScreensharingAgent", "ARDAgent"]
        return remoteNames.contains { info.executableName.localizedCaseInsensitiveContains($0) }
            || info.bundleID.localizedCaseInsensitiveContains("ScreenSharing")
            || info.bundleID.localizedCaseInsensitiveContains("remotedesktop")
    }

    private func lookupAppInfo(pid: pid_t) -> CachedAppInfo? {
        guard pid > 0 else { return nil }
        appCacheLock.lock()
        if let cached = appInfoCache[pid] {
            appCacheLock.unlock()
            return cached
        }
        appCacheLock.unlock()

        guard let app = NSRunningApplication(processIdentifier: pid) else {
            return nil
        }
        let info = CachedAppInfo(
            bundleID: app.bundleIdentifier ?? "",
            executableName: app.executableURL?.lastPathComponent ?? "",
            bundlePath: app.bundleURL?.standardizedFileURL.path,
            executablePath: app.executableURL?.standardizedFileURL.path
        )

        appCacheLock.lock()
        appInfoCache[pid] = info
        appCacheLock.unlock()
        return info
    }
}
