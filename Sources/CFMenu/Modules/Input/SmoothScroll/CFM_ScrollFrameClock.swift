// SPDX-License-Identifier: PolyForm-Strict-1.0.0
// Copyright (c) 2026 ClankerFarm

import Cocoa
import CoreVideo
import Foundation
import os

struct ScrollFrameTick {
    let timestamp: CFTimeInterval
    let interval: CFTimeInterval
}

struct ScrollFrameTiming {
    private static let referenceRate = 60.0
    static let referenceInterval = 1.0 / referenceRate
    static let legacy = ScrollFrameTiming(interval: referenceInterval, enabled: false)

    let scale: Double

    init(interval: CFTimeInterval, enabled: Bool) {
        if enabled && interval.isFinite && interval > 0 {
            scale = min(max(interval, 1.0 / 480.0), 0.1) * Self.referenceRate
        } else {
            scale = 1.0
        }
    }

    func fraction(_ baseline: Double) -> Double {
        guard scale != 1.0, baseline > 0.0, baseline < 1.0 else { return baseline }
        return -expm1(log1p(-baseline) * scale)
    }
}

struct ScrollPointAccumulator {
    private var targetPID: pid_t?
    private var remainder = (y: 0.0, x: 0.0)

    mutating func quantize(_ delta: (y: Double, x: Double), for pid: pid_t) -> (y: Double, x: Double) {
        if targetPID != pid {
            targetPID = pid
            remainder = (0.0, 0.0)
        }
        let y = Self.wholePoints(delta.y, remainder: &remainder.y)
        let x = Self.wholePoints(delta.x, remainder: &remainder.x)
        return (y, x)
    }

    private static func wholePoints(_ delta: Double, remainder: inout Double) -> Double {
        let sum = delta + remainder
        guard sum.isFinite else {
            remainder = 0.0
            return 0.0
        }
        let points = sum.rounded(.towardZero)
        remainder = sum - points
        return points
    }
}

final class ScrollDisplayLinkClock {
    var onTick: ((ScrollFrameTick) -> Void)?

    private var link: CVDisplayLink?
    private var preferredDisplayID: CGDirectDisplayID?
    private var preferredDisplayHz: Double?

    private var tickLock = os_unfair_lock_s()
    private var lastCallbackTime: CFTimeInterval = 0.0
    private var lastTickTimestamp: CFTimeInterval = 0.0

    private var keeper: Timer?
    private var lastRecreateAttempt: CFTimeInterval = 0.0
    private let recreateCooldown: CFTimeInterval = 3.0

    private var rateVerifyTimer: Timer?
    private var rateVerifyAttemptsLeft = 0
    private var isVerifying = false
    private let rateVerifyDelays: [TimeInterval] = [2.0, 4.0, 8.0]
    private let rateVerifyRatio = 0.7

    var isAvailable: Bool { link != nil }
    var isRunning: Bool { link.map { CVDisplayLinkIsRunning($0) } ?? false }

    deinit {
        stopMonitoring()
        stop()
        if let link {
            CVDisplayLinkSetOutputCallback(link, nil, nil)
        }
        link = nil
    }

    func setPreferredDisplay(at location: CGPoint?) {
        let displayInfo = Self.displayInfo(at: location)
        let newID = displayInfo?.id
        let newHz = displayInfo?.hz
        guard preferredDisplayID != newID || preferredDisplayHz != newHz else { return }
        let previousID = preferredDisplayID
        preferredDisplayID = newID
        preferredDisplayHz = newHz
        guard let current = link else { return }

        if let newID, previousID != newID {
            if CVDisplayLinkIsRunning(current) { CVDisplayLinkStop(current) }
            if bind(newID, to: current) == kCVReturnSuccess {
                scheduleRateVerify()
                return
            }
        }
        prepare()
    }

    private func bind(_ displayID: CGDirectDisplayID, to clock: CVDisplayLink) -> CVReturn {
        if CVDisplayLinkGetCurrentCGDisplay(clock) == displayID { return kCVReturnSuccess }
        return CVDisplayLinkSetCurrentCGDisplay(clock, displayID)
    }

    func prepare() {
        if let old = link {
            if CVDisplayLinkIsRunning(old) {
                CVDisplayLinkStop(old)
            }
            CVDisplayLinkSetOutputCallback(old, nil, nil)
            link = nil
        }

        var created: CVDisplayLink?
        let result = CVDisplayLinkCreateWithActiveCGDisplays(&created)
        if result == kCVReturnSuccess, let valid = created {
            if let displayID = preferredDisplayID {
                _ = bind(displayID, to: valid)
            }
            CVDisplayLinkSetOutputCallback(valid, { _, _, _, _, _, context in
                guard let context else { return kCVReturnSuccess }
                Unmanaged<ScrollDisplayLinkClock>.fromOpaque(context).takeUnretainedValue().fire()
                return kCVReturnSuccess
            }, Unmanaged.passUnretained(self).toOpaque())
            link = valid
            if !isVerifying { scheduleRateVerify() }
        } else {
            link = nil
        }
    }

    @discardableResult
    func start() -> Bool {
        if let valid = link {
            if CVDisplayLinkIsRunning(valid) { return true }
            markStarted()
            if CVDisplayLinkStart(valid) == kCVReturnSuccess { return true }
        }
        return rebuild() && isRunning
    }

    func stop() {
        if let valid = link, CVDisplayLinkIsRunning(valid) {
            CVDisplayLinkStop(valid)
        }
    }

    @discardableResult
    func rebuild() -> Bool {
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastRecreateAttempt >= recreateCooldown else { return false }
        lastRecreateAttempt = now
        prepare()
        if let valid = link {
            markStarted()
            _ = CVDisplayLinkStart(valid)
        }
        return true
    }

    private func markStarted() {
        os_unfair_lock_lock(&tickLock)
        lastCallbackTime = CFAbsoluteTimeGetCurrent()
        lastTickTimestamp = 0.0
        os_unfair_lock_unlock(&tickLock)
    }

    private func fire() {
        let now = CACurrentMediaTime()
        os_unfair_lock_lock(&tickLock)
        lastCallbackTime = CFAbsoluteTimeGetCurrent()
        let previous = lastTickTimestamp
        lastTickTimestamp = now
        os_unfair_lock_unlock(&tickLock)
        let interval = previous > 0 ? now - previous : nominalPeriod()
        onTick?(ScrollFrameTick(timestamp: now, interval: interval))
    }

    private func nominalPeriod() -> CFTimeInterval {
        guard let link else { return 1.0 / 60.0 }
        let hz = Self.nominalHz(link)
        return hz > 1 ? 1.0 / hz : 1.0 / 60.0
    }

    func startMonitoring() {
        keeper?.invalidate()
        keeper = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            self?.healthCheck()
        }
    }

    func stopMonitoring() {
        keeper?.invalidate()
        keeper = nil
        rateVerifyTimer?.invalidate()
        rateVerifyTimer = nil
        rateVerifyAttemptsLeft = 0
    }

    private func healthCheck() {
        guard let valid = link else {
            rebuild()
            return
        }
        if CVDisplayLinkIsRunning(valid) {
            os_unfair_lock_lock(&tickLock)
            let lastTime = lastCallbackTime
            os_unfair_lock_unlock(&tickLock)
            if lastTime > 0 && CFAbsoluteTimeGetCurrent() - lastTime > 2.0 {
                rebuild()
            }
        }
    }

    private func scheduleRateVerify() {
        rateVerifyAttemptsLeft = rateVerifyDelays.count
        armNextRateVerify()
    }

    private func armNextRateVerify() {
        rateVerifyTimer?.invalidate()
        guard rateVerifyAttemptsLeft > 0 else {
            rateVerifyTimer = nil
            return
        }
        let delay = rateVerifyDelays[rateVerifyDelays.count - rateVerifyAttemptsLeft]
        rateVerifyTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            self?.verifyRateAndFixIfNeeded()
        }
    }

    private func verifyRateAndFixIfNeeded() {
        rateVerifyAttemptsLeft -= 1
        guard let current = link else {
            rateVerifyTimer = nil
            return
        }
        let nominal = Self.nominalHz(current)
        let expectedHz = preferredDisplayHz ?? Self.maxActiveDisplayHz()
        let wrongDisplay = preferredDisplayID.map { CVDisplayLinkGetCurrentCGDisplay(current) != $0 } ?? false
        let slow = nominal > 1 && expectedHz > 1 && nominal < expectedHz * rateVerifyRatio
        guard wrongDisplay || slow else {
            rateVerifyTimer = nil
            rateVerifyAttemptsLeft = 0
            return
        }
        let wasRunning = CVDisplayLinkIsRunning(current)
        isVerifying = true
        prepare()
        isVerifying = false
        if wasRunning, let refreshed = link {
            markStarted()
            CVDisplayLinkStart(refreshed)
        }
        lastRecreateAttempt = 0
        armNextRateVerify()
    }

    static func nominalHz(_ link: CVDisplayLink) -> Double {
        let period = CVDisplayLinkGetNominalOutputVideoRefreshPeriod(link)
        guard period.timeValue != 0, period.timeScale != 0 else { return -1 }
        let seconds = Double(period.timeValue) / Double(period.timeScale)
        return seconds > 0 ? 1.0 / seconds : -1
    }

    static func maxActiveDisplayHz() -> Double {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return -1 }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return -1 }
        var mx = -1.0
        for id in ids.prefix(Int(count)) {
            if let hz = CGDisplayCopyDisplayMode(id)?.refreshRate, hz > mx {
                mx = hz
            }
        }
        return mx
    }

    private static func displayInfo(at location: CGPoint?) -> (id: CGDirectDisplayID, hz: Double)? {
        if let location {
            var count: UInt32 = 0
            var matchingID: CGDirectDisplayID = 0
            if CGGetDisplaysWithPoint(location, 1, &matchingID, &count) == .success, count > 0 {
                let hz = CGDisplayCopyDisplayMode(matchingID)?.refreshRate ?? -1.0
                return (matchingID, hz)
            }
        }
        let mainID = CGMainDisplayID()
        let hz = CGDisplayCopyDisplayMode(mainID)?.refreshRate ?? -1.0
        return (mainID, hz)
    }
}
