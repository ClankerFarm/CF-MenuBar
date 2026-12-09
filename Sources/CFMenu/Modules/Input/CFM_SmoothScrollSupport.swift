// SPDX-License-Identifier: PolyForm-Strict-1.0.0
// Copyright (c) 2026 ClankerFarm

import CoreGraphics
import Foundation

/// Modifier keys available for smooth-scroll hotkeys (dash, axis-shift, block).
enum ScrollModifierKey: String, CaseIterable, Identifiable {
    case none
    case option
    case shift
    case control
    case command

    var id: String { rawValue }

    init(storageValue: String) {
        self = ScrollModifierKey(rawValue: storageValue) ?? .none
    }

    var flag: CGEventFlags? {
        switch self {
        case .none: return nil
        case .option: return .maskAlternate
        case .shift: return .maskShift
        case .control: return .maskControl
        case .command: return .maskCommand
        }
    }

    func isPressed(in flags: CGEventFlags) -> Bool {
        guard let flag else { return false }
        return flags.contains(flag)
    }
}

/// Pure math, timing normalization, peak filtering, phase state machine, and
/// target interpolation engine for smooth mouse-wheel scrolling.
enum SmoothScrollSupport {
    static let stepRange: ClosedRange<Double> = 0.01...100.0
    static let defaultStep: Double = 33.6

    static let speedRange: ClosedRange<Double> = 1.0...10.0
    static let defaultSpeed: Double = 2.70

    static let durationRange: ClosedRange<Double> = 1.0...5.0
    static let defaultDuration: Double = 4.35

    static let defaultDeadZone: Double = 1.0
    static let dashAmplification: Double = 5.0

    static let frameInterval: TimeInterval = 1.0 / 60.0

    static func sanitizedStep(_ value: Double) -> Double {
        guard value.isFinite, value > 0 else { return defaultStep }
        return min(max(value, stepRange.lowerBound), stepRange.upperBound)
    }

    static func sanitizedSpeed(_ value: Double) -> Double {
        guard value.isFinite, value > 0 else { return defaultSpeed }
        return min(max(value, speedRange.lowerBound), speedRange.upperBound)
    }

    static func sanitizedDuration(_ value: Double) -> Double {
        guard value.isFinite, value > 0 else { return defaultDuration }
        return min(max(value, durationRange.lowerBound), durationRange.upperBound)
    }

    /// Maps user-facing duration (1.0...5.0) to a 60 Hz per-frame lerp fraction.
    /// Uses upperLimit = 5.2 so max slider (5.0) remains non-zero.
    static func durationTransition(for duration: Double) -> Double {
        let clamped = sanitizedDuration(duration)
        let upperLimit = 5.0 + 0.2
        let raw = 1.0 - (clamped / upperLimit).squareRoot()
        return Double(round(1000.0 * raw) / 1000.0)
    }

    /// Scales discrete/low-magnitude wheel deltas up to at least `step`, preserving sign.
    static func normalizeAxis(_ value: Double, minimumStep: Double) -> Double {
        guard value.isFinite, value != 0 else { return 0 }
        let mag = max(abs(value), minimumStep)
        return value > 0 ? mag : -mag
    }

    // MARK: - Frame Timing Normalization

    struct FrameTiming {
        static let referenceRate: Double = 60.0
        static let referenceInterval: TimeInterval = 1.0 / referenceRate
        static let legacy = FrameTiming(interval: referenceInterval, enabled: false)

        let scale: Double

        init(interval: TimeInterval, enabled: Bool) {
            if enabled, interval.isFinite, interval > 0 {
                scale = min(max(interval, 1.0 / 480.0), 0.1) * Self.referenceRate
            } else {
                scale = 1.0
            }
        }

        /// Equivalent decay fraction over `scale` reference frames.
        func fraction(_ baseline: Double) -> Double {
            guard scale != 1.0, baseline > 0, baseline < 1.0 else { return baseline }
            return -expm1(log1p(-baseline) * scale)
        }
    }

    // MARK: - Peak Filter (1-frame delayed EMA)

    struct PeakFilter {
        private var output: (y: Double, x: Double) = (0, 0)
        private var next: (y: Double, x: Double) = (0, 0)
        private var previousFrameScale: Double = 1.0

        mutating func fill(with input: (y: Double, x: Double), timing: FrameTiming = .legacy) -> (y: Double, x: Double) {
            let rescale = timing.scale / previousFrameScale
            previousFrameScale = timing.scale
            let y = next.y * rescale
            let x = next.x * rescale
            let weight = timing.fraction(0.23)
            output = (y, x)
            next = (y + weight * (input.y - y), x + weight * (input.x - x))
            return output
        }

        mutating func reset() {
            output = (0, 0)
            next = (0, 0)
            previousFrameScale = 1.0
        }
    }

    // MARK: - Fractional Point Accumulator

    struct PointAccumulator {
        private var targetPID: pid_t?
        private var remainder: (y: Double, x: Double) = (0, 0)

        mutating func quantize(_ delta: (y: Double, x: Double), for pid: pid_t) -> (y: Double, x: Double) {
            if targetPID != pid {
                targetPID = pid
                remainder = (0, 0)
            }
            let y = Self.wholePoints(delta.y, remainder: &remainder.y)
            let x = Self.wholePoints(delta.x, remainder: &remainder.x)
            return (y, x)
        }

        mutating func reset() {
            targetPID = nil
            remainder = (0, 0)
        }

        private static func wholePoints(_ delta: Double, remainder: inout Double) -> Double {
            let sum = delta + remainder
            guard sum.isFinite else {
                remainder = 0
                return 0
            }
            let points = sum.rounded(.towardZero)
            remainder = sum - points
            return points
        }
    }

    // MARK: - Trackpad Phase State Machine

    enum Phase: Equatable {
        case idle
        case hold
        case trackingBegin
        case trackingOngoing
        case trackingEnd
        case momentumBegin
        case momentumOngoing
        case momentumEnd
        case leave

        var values: (scroll: Double, momentum: Double) {
            switch self {
            case .idle: return (0.0, 0.0)
            case .hold: return (128.0, 0.0)
            case .trackingBegin: return (1.0, 0.0)
            case .trackingOngoing: return (2.0, 0.0)
            case .trackingEnd: return (4.0, 0.0)
            case .momentumBegin: return (0.0, 1.0)
            case .momentumOngoing: return (0.0, 2.0)
            case .momentumEnd: return (0.0, 3.0)
            case .leave: return (8.0, 0.0)
            }
        }
    }

    struct PhaseMachine {
        struct TransitionPlan {
            let queue: [(Phase, Phase?)]
            let target: (Phase, Phase?)?

            var isEmpty: Bool { queue.isEmpty && target == nil }
        }

        private(set) var phase: Phase = .idle
        private var pendingPhaseAfterDelivery: Phase?

        mutating func reset() {
            phase = .idle
            pendingPhaseAfterDelivery = nil
        }

        mutating func apply(phase next: Phase, autoAdvance: Phase? = nil) {
            phase = next
            pendingPhaseAfterDelivery = autoAdvance
        }

        mutating func didDeliverFrame() {
            if let nextPhase = pendingPhaseAfterDelivery {
                phase = nextPhase
                pendingPhaseAfterDelivery = nil
            }
        }

        func onManualInputDetected(isSeparated: Bool) -> TransitionPlan {
            if phase == .momentumBegin || phase == .momentumOngoing {
                if isSeparated {
                    return TransitionPlan(
                        queue: [(.momentumEnd, .idle), (.trackingBegin, .trackingOngoing)],
                        target: nil
                    )
                } else {
                    return TransitionPlan(
                        queue: [(.momentumEnd, .idle)],
                        target: (.trackingBegin, .trackingOngoing)
                    )
                }
            }
            if isSeparated {
                return TransitionPlan(queue: [(.trackingBegin, .trackingOngoing)], target: nil)
            }
            if phase == .trackingBegin || phase == .trackingOngoing {
                return TransitionPlan(queue: [], target: (.trackingOngoing, nil))
            }
            return TransitionPlan(queue: [], target: (.trackingBegin, .trackingOngoing))
        }

        func onManualInputEnded() -> TransitionPlan {
            switch phase {
            case .trackingBegin, .trackingOngoing:
                return TransitionPlan(queue: [], target: (.trackingEnd, nil))
            default:
                return TransitionPlan(queue: [], target: nil)
            }
        }

        func onMomentumStart() -> TransitionPlan {
            switch phase {
            case .trackingEnd, .momentumEnd:
                return TransitionPlan(queue: [], target: (.momentumBegin, .momentumOngoing))
            case .momentumBegin:
                return TransitionPlan(queue: [], target: (.momentumOngoing, nil))
            default:
                return TransitionPlan(queue: [], target: nil)
            }
        }

        func onMomentumOngoing() -> TransitionPlan {
            switch phase {
            case .momentumBegin:
                return TransitionPlan(queue: [], target: (.momentumOngoing, nil))
            default:
                return TransitionPlan(queue: [], target: nil)
            }
        }

        func onMomentumFinish() -> TransitionPlan {
            switch phase {
            case .momentumBegin, .momentumOngoing:
                return TransitionPlan(queue: [], target: (.momentumEnd, .idle))
            case .trackingBegin, .trackingOngoing, .trackingEnd:
                return TransitionPlan(queue: [], target: (.trackingEnd, .idle))
            default:
                return TransitionPlan(queue: [], target: nil)
            }
        }
    }

    // MARK: - Core Interpolation Engine

    struct StepOutcome {
        let emittedDelta: (y: Double, x: Double)?
        let phaseActions: [(phase: Phase, emitImmediately: Bool, zeroDelta: Bool)]
        let stopPhase: Phase?
    }

    struct Engine {
        static let manualContinuationThreshold: TimeInterval = 0.18
        static let manualSeparationThreshold: TimeInterval = 0.45
        static let trackingEndAdvance: TimeInterval = 0.04
        static let momentumEndDelay: TimeInterval = 0.13

        private var current: (y: Double, x: Double) = (0, 0)
        private var delta: (y: Double, x: Double) = (0, 0)
        private var buffer: (y: Double, x: Double) = (0, 0)
        private var filter = PeakFilter()
        private(set) var phaseMachine = PhaseMachine()
        private var pointAccumulator = PointAccumulator()

        private var durationTransition: Double = SmoothScrollSupport.durationTransition(for: SmoothScrollSupport.defaultDuration)
        private var lastManualEventTime: TimeInterval = 0
        private var manualInputEnded = true
        private var momentumActive = false
        private var momentumEndScheduledTime: TimeInterval?
        private var trackingEndScheduledTime: TimeInterval?

        var isActive: Bool {
            !manualInputEnded || momentumActive || buffer.y != current.y || buffer.x != current.x
        }

        mutating func update(y: Double,
                             x: Double,
                             speed: Double,
                             amplification: Double,
                             duration: Double,
                             now: TimeInterval) -> [(phase: Phase, zeroDelta: Bool)] {
            durationTransition = SmoothScrollSupport.durationTransition(for: duration)

            if y * delta.y > 0 {
                buffer.y += y * speed * amplification
            } else {
                buffer.y = y * speed * amplification
                current.y = 0
            }
            if x * delta.x > 0 {
                buffer.x += x * speed * amplification
            } else {
                buffer.x = x * speed * amplification
                current.x = 0
            }
            delta = (y, x)

            let interval = lastManualEventTime > 0 ? (now - lastManualEventTime) : nil
            let separatedByTime = interval == nil || (interval! >= Self.manualSeparationThreshold)
            let phase = phaseMachine.phase
            let separatedPhase = (phase == .idle || phase == .leave || phase == .momentumEnd || phase == .trackingEnd)
            let separated = manualInputEnded || separatedByTime || separatedPhase
            if separated {
                pointAccumulator.reset()
            }

            let plan = phaseMachine.onManualInputDetected(isSeparated: separated)
            var immediatePhases: [(phase: Phase, zeroDelta: Bool)] = []
            for item in plan.queue {
                phaseMachine.apply(phase: item.0, autoAdvance: item.1)
                immediatePhases.append((item.0, true))
            }
            if let target = plan.target {
                phaseMachine.apply(phase: target.0, autoAdvance: target.1)
            }

            lastManualEventTime = now
            manualInputEnded = false
            momentumActive = false
            momentumEndScheduledTime = nil
            trackingEndScheduledTime = nil

            return immediatePhases
        }

        mutating func step(interval: TimeInterval,
                           now: TimeInterval,
                           shifting: Bool,
                           deadZone: Double = SmoothScrollSupport.defaultDeadZone,
                           normalizeTiming: Bool,
                           quantizePID: pid_t?) -> StepOutcome {
            let timing = FrameTiming(interval: interval, enabled: normalizeTiming)
            let transition = timing.fraction(durationTransition)

            let frameY = (buffer.y - current.y) * transition
            let frameX = (buffer.x - current.x) * transition
            current.y += frameY
            current.x += frameX

            let filled = filter.fill(with: (frameY, frameX), timing: timing)
            let shifted: (y: Double, x: Double)
            if shifting, filled.y != 0, filled.x == 0 {
                shifted = (0, filled.y)
            } else {
                shifted = filled
            }

            var phaseActions: [(phase: Phase, emitImmediately: Bool, zeroDelta: Bool)] = []

            if !manualInputEnded, lastManualEventTime > 0, now - lastManualEventTime > Self.manualContinuationThreshold {
                let endPlan = phaseMachine.onManualInputEnded()
                if !endPlan.isEmpty {
                    for item in endPlan.queue {
                        phaseMachine.apply(phase: item.0, autoAdvance: item.1)
                        phaseActions.append((item.0, true, true))
                    }
                    if let target = endPlan.target {
                        phaseMachine.apply(phase: target.0, autoAdvance: target.1)
                        phaseActions.append((target.0, true, true))
                    }
                }
                manualInputEnded = true
                if trackingEndScheduledTime == nil {
                    trackingEndScheduledTime = now + Self.trackingEndAdvance
                }
            }

            let residualY = buffer.y - current.y
            let residualX = buffer.x - current.x
            let residualMagnitude = max(abs(residualY), abs(residualX))

            if manualInputEnded, residualMagnitude > deadZone {
                let plan = momentumActive ? phaseMachine.onMomentumOngoing() : phaseMachine.onMomentumStart()
                if let target = plan.target {
                    phaseMachine.apply(phase: target.0, autoAdvance: target.1)
                }
                momentumActive = true
                momentumEndScheduledTime = nil
                trackingEndScheduledTime = nil
            } else if momentumActive, residualMagnitude <= deadZone {
                if momentumEndScheduledTime == nil {
                    momentumEndScheduledTime = now + Self.momentumEndDelay
                }
            } else {
                momentumEndScheduledTime = nil
                if momentumActive {
                    momentumActive = false
                }
            }

            let frameDeadZone = deadZone * timing.scale
            let outputMagnitude = max(abs(shifted.y), abs(shifted.x))
            var emittedDelta: (y: Double, x: Double)?
            if outputMagnitude > frameDeadZone {
                if normalizeTiming, let quantizePID {
                    emittedDelta = pointAccumulator.quantize(shifted, for: quantizePID)
                } else {
                    emittedDelta = shifted
                }
            }

            var stopPhase: Phase?
            if let scheduled = momentumEndScheduledTime, momentumActive, now >= scheduled {
                momentumEndScheduledTime = nil
                momentumActive = false
                stopPhase = .momentumEnd
            }
            if stopPhase == nil, manualInputEnded, !momentumActive, residualMagnitude <= deadZone {
                let pendingStop = trackingEndScheduledTime != nil && now >= trackingEndScheduledTime!
                if pendingStop, outputMagnitude <= frameDeadZone {
                    trackingEndScheduledTime = nil
                    stopPhase = .trackingEnd
                }
            } else {
                trackingEndScheduledTime = nil
            }

            return StepOutcome(emittedDelta: emittedDelta, phaseActions: phaseActions, stopPhase: stopPhase)
        }

        mutating func finishStop(requestedPhase: Phase) -> Phase? {
            let plan = (requestedPhase == .momentumEnd)
                ? phaseMachine.onMomentumFinish()
                : phaseMachine.onManualInputEnded()
            if let target = plan.target {
                phaseMachine.apply(phase: target.0, autoAdvance: target.1)
                return target.0
            }
            return nil
        }

        mutating func didDeliverFrame() {
            phaseMachine.didDeliverFrame()
        }

        mutating func reset() {
            current = (0, 0)
            delta = (0, 0)
            buffer = (0, 0)
            filter.reset()
            phaseMachine.reset()
            pointAccumulator.reset()
            manualInputEnded = true
            momentumActive = false
            lastManualEventTime = 0
            momentumEndScheduledTime = nil
            trackingEndScheduledTime = nil
        }
    }

    // MARK: - Legacy Carry Helpers (shared with ScrollWheelSupport)

    static func wholePixels(_ distance: Double, carry: Double) -> (pixels: Double, carry: Double) {
        let total = distance + carry
        guard total.isFinite else { return (0, 0) }
        let whole = total.rounded(.towardZero)
        return (whole, total - whole)
    }

    static func carry(_ current: Double, continuing distance: Double) -> Double {
        (current != 0 && distance != 0 && (current < 0) != (distance < 0)) ? 0 : current
    }
}
