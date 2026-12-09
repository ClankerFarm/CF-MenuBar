// SPDX-License-Identifier: PolyForm-Strict-1.0.0
// Copyright (c) 2026 ClankerFarm

import Cocoa
import Foundation
import os

enum ScrollAxisType {
    case Y
    case X
}

struct ScrollAxisData {
    var scrollFix: Int64 = 0
    var scrollPt: Double = 0.0
    var scrollFixPt: Double = 0.0
    var fixed: Bool = false
    var valid: Bool = false
    var usableValue: Double = 0.0
}

final class ScrollEventData {
    let event: CGEvent
    var Y: ScrollAxisData
    var X: ScrollAxisData

    init(with cgEvent: CGEvent) {
        self.event = cgEvent
        self.Y = Self.initEvent(event: cgEvent, axis: .Y)
        self.X = Self.initEvent(event: cgEvent, axis: .X)
    }

    func isTrackpad(logitechDaemonPID: pid_t?) -> Bool {
        var detected = false
        if event.getDoubleValueField(.scrollWheelEventMomentumPhase) != 0.0
            || event.getDoubleValueField(.scrollWheelEventScrollPhase) != 0.0 {
            detected = true
        } else if event.getDoubleValueField(.scrollWheelEventScrollCount) != 0.0 {
            detected = true
        }
        if detected, let logitechPID = logitechDaemonPID {
            let sourceProcessID = pid_t(event.getIntegerValueField(.eventSourceUnixProcessID))
            if sourceProcessID == logitechPID {
                detected = false
            }
        }
        return detected
    }

    private static func initEvent(event: CGEvent, axis: ScrollAxisType) -> ScrollAxisData {
        var data = ScrollAxisData()
        if axis == .Y {
            data.scrollFix = Int64(event.getIntegerValueField(.scrollWheelEventDeltaAxis1))
            data.scrollPt = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
            data.scrollFixPt = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        } else {
            data.scrollFix = Int64(event.getIntegerValueField(.scrollWheelEventDeltaAxis2))
            data.scrollPt = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2)
            data.scrollFixPt = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2)
        }

        if data.scrollPt != 0.0 {
            data.fixed = false
            data.valid = true
            data.usableValue = data.scrollPt
        } else if data.scrollFixPt != 0.0 {
            data.fixed = true
            data.valid = true
            data.usableValue = data.scrollFixPt
        } else if data.scrollFix != 0 {
            data.fixed = true
            data.valid = true
            data.usableValue = Double(data.scrollFix)
        }
        return data
    }

    func reverseY() {
        event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: -Y.scrollFix)
        event.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: -Y.scrollPt)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: -Y.scrollFixPt)
        Y.usableValue = -Y.usableValue
    }

    func reverseX() {
        event.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: -X.scrollFix)
        event.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: -X.scrollPt)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: -X.scrollFixPt)
        X.usableValue = -X.usableValue
    }

    func normalizeY(_ threshold: Double) {
        let usable = Y.usableValue
        Y.usableValue = usable > 0.0 ? max(usable.magnitude, threshold) : -max(usable.magnitude, threshold)
    }

    func normalizeX(_ threshold: Double) {
        let usable = X.usableValue
        X.usableValue = usable > 0.0 ? max(usable.magnitude, threshold) : -max(usable.magnitude, threshold)
    }

    func clearY() {
        event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: 0)
        event.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: 0.0)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: 0.0)
        Y.scrollFix = 0
        Y.scrollPt = 0.0
        Y.scrollFixPt = 0.0
        Y.usableValue = 0.0
    }

    func clearX() {
        event.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: 0)
        event.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: 0.0)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: 0.0)
        X.scrollFix = 0
        X.scrollPt = 0.0
        X.scrollFixPt = 0.0
        X.usableValue = 0.0
    }
}

enum ScrollInterpolator {
    static func lerp(src: Double, dest: Double, trans: Double) -> Double {
        let x = dest - src
        return x * trans
    }
}

final class ScrollPeakFilter {
    private var output = (y: 0.0, x: 0.0)
    private var next = (y: 0.0, x: 0.0)
    private var previousFrameScale = 1.0

    func fill(with nextValue: (y: Double, x: Double), timing: ScrollFrameTiming = .legacy) -> (y: Double, x: Double) {
        let rescale = timing.scale / previousFrameScale
        previousFrameScale = timing.scale
        let y = next.y * rescale
        let x = next.x * rescale
        let weight = timing.fraction(0.23)
        output = (y, x)
        next = (y + weight * (nextValue.y - y), x + weight * (nextValue.x - x))
        return output
    }

    func value() -> (y: Double, x: Double) {
        output
    }

    func reset() {
        output = (0.0, 0.0)
        next = (0.0, 0.0)
        previousFrameScale = 1.0
    }
}

enum ScrollPhase: Equatable {
    case idle
    case hold
    case trackingBegin
    case trackingOngoing
    case trackingEnd
    case momentumBegin
    case momentumOngoing
    case momentumEnd
    case leave
}

enum ScrollPhaseItem {
    case scroll
    case momentum
}

let ScrollPhaseValueMapping: [ScrollPhase: [ScrollPhaseItem: Double]] = [
    .idle: [.scroll: 0.0, .momentum: 0.0],
    .hold: [.scroll: 128.0, .momentum: 0.0],
    .trackingBegin: [.scroll: 1.0, .momentum: 0.0],
    .trackingOngoing: [.scroll: 2.0, .momentum: 0.0],
    .trackingEnd: [.scroll: 4.0, .momentum: 0.0],
    .momentumBegin: [.scroll: 0.0, .momentum: 1.0],
    .momentumOngoing: [.scroll: 0.0, .momentum: 2.0],
    .momentumEnd: [.scroll: 0.0, .momentum: 3.0],
    .leave: [.scroll: 8.0, .momentum: 0.0],
]

final class ScrollPhaseMachine {
    static let shared = ScrollPhaseMachine()

    private(set) var phase: ScrollPhase = .idle
    private var pendingPhaseAfterDelivery: ScrollPhase?

    struct TransitionPlan {
        let queue: [(ScrollPhase, ScrollPhase?)]
        let target: (ScrollPhase, ScrollPhase?)?
    }

    private init() {}

    private func transition(to next: ScrollPhase, autoAdvance: ScrollPhase? = nil) {
        phase = next
        pendingPhaseAfterDelivery = autoAdvance
    }

    private func plan(extra queue: [(ScrollPhase, ScrollPhase?)] = [], target: (ScrollPhase, ScrollPhase?)? = nil) -> TransitionPlan {
        TransitionPlan(queue: queue, target: target)
    }

    func reset() {
        phase = .idle
        pendingPhaseAfterDelivery = nil
    }

    func onManualInputDetected(isSeparated: Bool) -> TransitionPlan {
        if phase == .momentumBegin || phase == .momentumOngoing {
            if isSeparated {
                return plan(extra: [(.momentumEnd, .idle), (.trackingBegin, .trackingOngoing)])
            } else {
                return plan(
                    extra: [(.momentumEnd, .idle)],
                    target: (.trackingBegin, .trackingOngoing)
                )
            }
        }
        if isSeparated {
            return plan(extra: [(.trackingBegin, .trackingOngoing)])
        }
        if phase == .trackingBegin || phase == .trackingOngoing {
            return plan(target: (.trackingOngoing, nil))
        }
        return plan(target: (.trackingBegin, .trackingOngoing))
    }

    func onManualInputEnded() -> TransitionPlan {
        switch phase {
        case .trackingBegin, .trackingOngoing:
            return plan(target: (.trackingEnd, nil))
        default:
            return plan()
        }
    }

    func onMomentumStart() -> TransitionPlan {
        switch phase {
        case .trackingEnd, .momentumEnd:
            return plan(target: (.momentumBegin, .momentumOngoing))
        case .momentumBegin:
            return plan(target: (.momentumOngoing, nil))
        default:
            return plan()
        }
    }

    func onMomentumOngoing() -> TransitionPlan {
        switch phase {
        case .momentumBegin:
            return plan(target: (.momentumOngoing, nil))
        default:
            return plan()
        }
    }

    func onMomentumFinish() -> TransitionPlan {
        switch phase {
        case .momentumBegin, .momentumOngoing:
            return plan(target: (.momentumEnd, .idle))
        case .trackingBegin, .trackingOngoing, .trackingEnd:
            return plan(target: (.trackingEnd, .idle))
        default:
            return plan()
        }
    }

    func didDeliverFrame() {
        if let nextPhase = pendingPhaseAfterDelivery {
            phase = nextPhase
            pendingPhaseAfterDelivery = nil
        }
    }

    func apply(phase next: ScrollPhase, autoAdvance: ScrollPhase? = nil) {
        transition(to: next, autoAdvance: autoAdvance)
    }
}

final class ScrollPosterEngine {
    static let shared = ScrollPosterEngine()

    private let filter = ScrollPeakFilter()
    private let clock = ScrollDisplayLinkClock()
    private var clockSessionActive = false
    private var inputLocation: CGPoint?

    private var clockRevision: UInt64 = 0
    private var inputRevision: UInt64 = 0
    private var frameStopScheduled = false

    private var current = (y: 0.0, x: 0.0)
    private var delta = (y: 0.0, x: 0.0)
    private var buffer = (y: 0.0, x: 0.0)
    private var pointAccumulator = ScrollPointAccumulator()

    private var shifting = false
    private var duration: Double = ScrollPosterEngine.durationTransition(ScrollProfile.default.duration)

    private var lastManualEventTime: CFTimeInterval = 0.0
    private var manualInputEnded = true
    private var momentumActive = false
    private var momentumEndScheduledTime: CFTimeInterval?
    private var trackingEndScheduledTime: CFTimeInterval?

    private let manualContinuationThreshold: CFTimeInterval = 0.18
    private let manualSeparationThreshold: CFTimeInterval = 0.45
    private let trackingEndAdvance: CFTimeInterval = 0.04
    private let momentumEndDelay: CFTimeInterval = 0.13

    private var stateLock = os_unfair_lock_s()
    private let dispatchContext = ScrollDispatchContext.shared

    private struct ConfigSnapshot {
        var simTrackpadEnabled: Bool
        var deadZone: Double
        var normalizesTiming: Bool
        var targetBundleID: String
    }

    private var config = ConfigSnapshot(
        simTrackpadEnabled: false,
        deadZone: 1.0,
        normalizesTiming: false,
        targetBundleID: ""
    )

    var isAvailable: Bool {
        clock.isAvailable || !clockSessionActive
    }

    private init() {
        bindClock()
    }

    func create() {
        clock.prepare()
    }

    func startKeeper() {
        clock.startMonitoring()
    }

    func stopKeeper() {
        clock.stopMonitoring()
    }

    @discardableResult
    func recreateDisplayLink() -> Bool {
        clock.rebuild()
    }

    func updateShifting(enable: Bool) {
        os_unfair_lock_lock(&stateLock)
        shifting = enable
        os_unfair_lock_unlock(&stateLock)
    }

    private func shift(with nextValue: (y: Double, x: Double)) -> (y: Double, x: Double) {
        if shifting {
            if nextValue.y != 0.0 && nextValue.x == 0.0 {
                return (y: nextValue.x, x: nextValue.y)
            } else {
                return (y: nextValue.y, x: nextValue.x)
            }
        } else {
            return (y: nextValue.y, x: nextValue.x)
        }
    }

    @discardableResult
    func update(
        event: CGEvent,
        duration: Double,
        y: Double,
        x: Double,
        speed: Double,
        amplification: Double = 1.0,
        targetPID: pid_t? = nil,
        targetBundleID: String = "",
        simTrackpad: Bool,
        normalizeTiming: Bool
    ) -> Self {
        guard dispatchContext.capture(event: event, targetPID: targetPID) else {
            return self
        }
        if !clockSessionActive && inputLocation == nil && normalizeTiming {
            inputLocation = event.location
        }

        os_unfair_lock_lock(&stateLock)
        defer { os_unfair_lock_unlock(&stateLock) }

        inputRevision &+= 1
        frameStopScheduled = !clockSessionActive
        config = ConfigSnapshot(
            simTrackpadEnabled: simTrackpad,
            deadZone: 1.0,
            normalizesTiming: clockSessionActive ? config.normalizesTiming : normalizeTiming,
            targetBundleID: targetBundleID
        )
        self.duration = duration

        if y * delta.y > 0 {
            buffer.y += y * speed * amplification
        } else {
            buffer.y = y * speed * amplification
            current.y = 0.0
        }
        if x * delta.x > 0 {
            buffer.x += x * speed * amplification
        } else {
            buffer.x = x * speed * amplification
            current.x = 0.0
        }
        delta = (y: y, x: x)

        let now = CFAbsoluteTimeGetCurrent()
        let interval = lastManualEventTime > 0.0 ? now - lastManualEventTime : nil
        let separatedByTime = interval == nil ? true : interval! >= manualSeparationThreshold
        let phase = ScrollPhaseMachine.shared.phase
        let separatedPhase = (phase == .idle || phase == .leave || phase == .momentumEnd || phase == .trackingEnd)
        let separated = manualInputEnded || separatedByTime || separatedPhase
        if separated {
            pointAccumulator = ScrollPointAccumulator()
        }
        let plan = ScrollPhaseMachine.shared.onManualInputDetected(isSeparated: separated)
        perform(plan, emitTargetImmediately: false)
        lastManualEventTime = now
        manualInputEnded = false
        momentumActive = false
        momentumEndScheduledTime = nil
        trackingEndScheduledTime = nil
        return self
    }

    func tryStart() {
        if !clockSessionActive {
            os_unfair_lock_lock(&stateLock)
            let normalizesTiming = config.normalizesTiming
            frameStopScheduled = false
            os_unfair_lock_unlock(&stateLock)
            clock.setPreferredDisplay(at: normalizesTiming ? inputLocation : nil)
        }
        if clock.start() {
            clockSessionActive = true
        } else {
            reset()
        }
    }

    func brake() {
        os_unfair_lock_lock(&stateLock)
        buffer = current
        pointAccumulator = ScrollPointAccumulator()
        perform(ScrollPhaseMachine.shared.onMomentumFinish(), emitTargetImmediately: true)
        manualInputEnded = true
        momentumActive = false
        momentumEndScheduledTime = nil
        os_unfair_lock_unlock(&stateLock)
    }

    func reset() {
        clockSessionActive = false
        inputLocation = nil
        dispatchContext.invalidateAll()
        os_unfair_lock_lock(&stateLock)
        inputRevision &+= 1
        frameStopScheduled = true
        resetUnlocked()
        os_unfair_lock_unlock(&stateLock)
    }

    func stop(_ requestedPhase: ScrollPhase = .momentumEnd) {
        clockSessionActive = false
        inputLocation = nil
        os_unfair_lock_lock(&stateLock)
        inputRevision &+= 1
        frameStopScheduled = true
        os_unfair_lock_unlock(&stateLock)

        clock.stop()
        dispatchContext.advanceGeneration()

        os_unfair_lock_lock(&stateLock)
        let enableSimTrackpad = config.simTrackpadEnabled
        let plan = requestedPhase == .momentumEnd
            ? ScrollPhaseMachine.shared.onMomentumFinish()
            : ScrollPhaseMachine.shared.onManualInputEnded()

        if enableSimTrackpad {
            perform(plan, emitTargetImmediately: true)
        } else if let snapshot = dispatchContext.preparePostingSnapshot(),
                  config.targetBundleID == "com.google.Chrome",
                  let phaseValues = phaseValues(for: .trackingEnd) {
            _ = post(
                snapshot,
                (y: 0.0, x: 0.0),
                phaseOverride: phaseValues,
                fallbackToCurrentPhase: false
            )
        }
        manualInputEnded = true
        momentumActive = false
        resetUnlocked()
        os_unfair_lock_unlock(&stateLock)
    }

    private func resetUnlocked() {
        dispatchContext.clearContext()
        current = (y: 0.0, x: 0.0)
        delta = (y: 0.0, x: 0.0)
        buffer = (y: 0.0, x: 0.0)
        pointAccumulator = ScrollPointAccumulator()
        filter.reset()
        ScrollPhaseMachine.shared.reset()
        manualInputEnded = true
        momentumActive = false
        lastManualEventTime = 0.0
        momentumEndScheduledTime = nil
        trackingEndScheduledTime = nil
    }

    private func bindClock() {
        let revision = clockRevision
        clock.onTick = { [weak self] tick in
            self?.processing(tick, clockRevision: revision)
        }
    }

    private func perform(
        _ plan: ScrollPhaseMachine.TransitionPlan,
        emitTargetImmediately: Bool,
        delta: (y: Double, x: Double) = (0.0, 0.0)
    ) {
        if plan.queue.isEmpty && plan.target == nil {
            return
        }
        for item in plan.queue {
            emitPhase(item, delta: delta)
        }
        if let target = plan.target {
            if emitTargetImmediately {
                emitPhase(target, delta: delta)
            } else {
                ScrollPhaseMachine.shared.apply(phase: target.0, autoAdvance: target.1)
            }
        }
    }

    private func emitPhase(_ item: (ScrollPhase, ScrollPhase?), delta: (y: Double, x: Double)) {
        ScrollPhaseMachine.shared.apply(phase: item.0, autoAdvance: item.1)
        guard let snapshot = dispatchContext.preparePostingSnapshot() else {
            ScrollPhaseMachine.shared.didDeliverFrame()
            return
        }
        let phaseOverride = config.simTrackpadEnabled ? phaseValues(for: item.0) : nil
        _ = post(snapshot, delta, phaseOverride: phaseOverride, fallbackToCurrentPhase: false)
    }

    private func processing(_ tick: ScrollFrameTick, clockRevision: UInt64) {
        var pendingStopPhase: ScrollPhase?
        os_unfair_lock_lock(&stateLock)
        guard self.clockRevision == clockRevision, !frameStopScheduled else {
            os_unfair_lock_unlock(&stateLock)
            return
        }

        let timing = config.normalizesTiming
            ? ScrollFrameTiming(interval: tick.interval, enabled: true)
            : .legacy
        let transition = timing.fraction(duration)

        let frame = (
            y: ScrollInterpolator.lerp(src: current.y, dest: buffer.y, trans: transition),
            x: ScrollInterpolator.lerp(src: current.x, dest: buffer.x, trans: transition)
        )
        current = (
            y: current.y + frame.y,
            x: current.x + frame.x
        )

        let filledValue = filter.fill(with: frame, timing: timing)
        let shiftedValue = shift(with: filledValue)

        let now = CFAbsoluteTimeGetCurrent()
        if !manualInputEnded && lastManualEventTime > 0.0 && now - lastManualEventTime > manualContinuationThreshold {
            let endPlan = ScrollPhaseMachine.shared.onManualInputEnded()
            if !(endPlan.queue.isEmpty && endPlan.target == nil) {
                perform(endPlan, emitTargetImmediately: true)
            }
            manualInputEnded = true
            if trackingEndScheduledTime == nil {
                trackingEndScheduledTime = now + trackingEndAdvance
            }
        }

        let residualY = buffer.y - current.y
        let residualX = buffer.x - current.x
        let residualMagnitude = max(residualY.magnitude, residualX.magnitude)
        let deadZone = config.deadZone

        if manualInputEnded && residualMagnitude > deadZone {
            if !momentumActive {
                perform(ScrollPhaseMachine.shared.onMomentumStart(), emitTargetImmediately: false)
                momentumActive = true
            } else {
                perform(ScrollPhaseMachine.shared.onMomentumOngoing(), emitTargetImmediately: false)
            }
            momentumEndScheduledTime = nil
            trackingEndScheduledTime = nil
        } else if momentumActive && residualMagnitude <= deadZone {
            if momentumEndScheduledTime == nil {
                momentumEndScheduledTime = now + momentumEndDelay
            }
        } else {
            momentumEndScheduledTime = nil
            if momentumActive {
                momentumActive = false
            }
        }

        let frameDeadZone = deadZone * timing.scale
        let outputMagnitude = max(abs(shiftedValue.y), abs(shiftedValue.x))
        if outputMagnitude > frameDeadZone {
            postFrame(shiftedValue)
        }

        if let scheduled = momentumEndScheduledTime, momentumActive {
            if now >= scheduled {
                momentumEndScheduledTime = nil
                momentumActive = false
                pendingStopPhase = .momentumEnd
            }
        }
        if pendingStopPhase == nil && manualInputEnded && !momentumActive && residualMagnitude <= deadZone {
            let pendingStop = trackingEndScheduledTime != nil && now >= trackingEndScheduledTime!
            let outputSettled = outputMagnitude <= frameDeadZone
            if pendingStop && outputSettled {
                trackingEndScheduledTime = nil
                pendingStopPhase = .trackingEnd
            }
        } else {
            trackingEndScheduledTime = nil
        }

        let capturedInputRevision = self.inputRevision
        frameStopScheduled = pendingStopPhase != nil
        os_unfair_lock_unlock(&stateLock)

        guard let phase = pendingStopPhase else { return }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            os_unfair_lock_lock(&self.stateLock)
            let isCurrent = self.frameStopScheduled
                && self.inputRevision == capturedInputRevision
                && self.clockRevision == clockRevision
            os_unfair_lock_unlock(&self.stateLock)
            if isCurrent {
                self.stop(phase)
            }
        }
    }

    private func phaseValues(for phase: ScrollPhase) -> (scroll: Double, momentum: Double)? {
        guard let scrollValue = ScrollPhaseValueMapping[phase]?[.scroll],
              let momentumValue = ScrollPhaseValueMapping[phase]?[.momentum] else {
            return nil
        }
        return (scroll: scrollValue, momentum: momentumValue)
    }

    @discardableResult
    private func post(
        _ snapshot: ScrollDispatchContext.PostingSnapshot,
        _ v: (y: Double, x: Double),
        phaseOverride: (scroll: Double, momentum: Double)? = nil,
        fallbackToCurrentPhase: Bool = true
    ) -> Bool {
        if let override = phaseOverride {
            snapshot.event.setDoubleValueField(.scrollWheelEventScrollPhase, value: override.scroll)
            snapshot.event.setDoubleValueField(.scrollWheelEventMomentumPhase, value: override.momentum)
        } else if fallbackToCurrentPhase,
                  config.simTrackpadEnabled,
                  let currentPhaseValues = phaseValues(for: ScrollPhaseMachine.shared.phase) {
            snapshot.event.setDoubleValueField(.scrollWheelEventScrollPhase, value: currentPhaseValues.scroll)
            snapshot.event.setDoubleValueField(.scrollWheelEventMomentumPhase, value: currentPhaseValues.momentum)
        }

        snapshot.event.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: v.y)
        snapshot.event.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: v.x)
        snapshot.event.setDoubleValueField(.scrollWheelEventIsContinuous, value: 1.0)
        snapshot.event.setIntegerValueField(.eventSourceUserData, value: ScrollWheelSupport.syntheticTag)

        dispatchContext.enqueue(snapshot)
        ScrollPhaseMachine.shared.didDeliverFrame()
        return true
    }

    private func postFrame(_ delta: (y: Double, x: Double)) {
        guard let snapshot = dispatchContext.preparePostingSnapshot() else { return }
        if config.normalizesTiming {
            post(snapshot, pointAccumulator.quantize(delta, for: snapshot.targetPID))
        } else {
            post(snapshot, delta)
        }
    }

    static func durationTransition(_ duration: Double) -> Double {
        let clamped = max(1.0, min(5.0, duration))
        let upperLimit = 5.2
        let raw = 1.0 - (clamped / upperLimit).squareRoot()
        return Double(round(1000.0 * raw) / 1000.0)
    }
}
