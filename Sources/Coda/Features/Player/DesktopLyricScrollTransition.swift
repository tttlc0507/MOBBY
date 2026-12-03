// SPDX-License-Identifier: GPL-3.0-only
// Adapted from MeloX DesktopLyricsScrollView, AppleMusicLyricsLinePositionPlanner,
// AppleMusicLyricsDynamicSpring, and LyricMovementTransition at 09713edb847a.
// See ThirdPartyNotices/MeloX.md.
#if os(macOS)
import SwiftUI

struct DesktopLyricScrollTransition {
    struct SpringSpec {
        let stiffness: Double
        let damping: Double
        let spring: Spring

        init(stiffness: Double, damping: Double) {
            self.stiffness = stiffness
            self.damping = damping
            self.spring = Spring(mass: 1, stiffness: stiffness, damping: damping, allowOverDamping: true)
        }
    }

    let id = UUID()
    let targetIndex: Int
    let originIndex: Int?
    let originOffset: CGFloat
    let estimatedDelta: CGFloat
    let initialY: [Int: CGFloat]
    let baseOffsets: [Int: CGFloat]
    let visibleAtOrigin: Set<Int>
    let springSpec: SpringSpec
    let maximumDuration: TimeInterval?
    private(set) var startedAt: Date?
    private(set) var duration: TimeInterval = 0
    private var rows: [Int: Row] = [:]

    struct Row {
        let initialOffset: CGFloat
        let delay: TimeInterval
        let springSpec: SpringSpec
        let settlingDuration: TimeInterval
        let timeScale: Double
        let startedAt: Date

        /// Analytical offset at `date`, used only when a rapid subsequent line
        /// interrupts an in-flight GPU spring so the next cascade starts seamlessly.
        func offset(at date: Date) -> CGFloat {
            let elapsed = date.timeIntervalSince(startedAt) - delay
            guard elapsed > 0 else { return initialOffset }
            guard elapsed < settlingDuration else { return 0 }
            let progress = springSpec.spring.value(target: 1, initialVelocity: 0, time: elapsed * timeScale)
            return initialOffset * (1 - progress)
        }

        /// Native Core Animation spring evaluated on the GPU at full ProMotion 120Hz.
        var animation: Animation {
            let scaledStiffness = springSpec.stiffness * timeScale * timeScale
            let scaledDamping = springSpec.damping * timeScale
            return .interpolatingSpring(mass: 1, stiffness: scaledStiffness, damping: scaledDamping)
                .delay(delay)
        }
    }

    init(
        targetIndex: Int, originIndex: Int?, originOffset: CGFloat, estimatedDelta: CGFloat,
        frames: [Int: CGRect], viewportHeight: CGFloat, timedWordGap: TimeInterval?,
        maximumDuration: TimeInterval?, carrying previous: Self?
    ) {
        self.targetIndex = targetIndex
        self.originIndex = originIndex
        self.originOffset = originOffset
        self.estimatedDelta = estimatedDelta
        self.maximumDuration = maximumDuration
        springSpec = Self.lineChangeSpring(timedWordGap: timedWordGap)
        let now = Date.now
        var initialMap: [Int: CGFloat] = [:]
        var baseOffsetMap: [Int: CGFloat] = [:]
        initialMap.reserveCapacity(frames.count)
        baseOffsetMap.reserveCapacity(frames.count)
        for (index, frame) in frames {
            let restY = frame.minY + originOffset
            let presentationY = previous?.presentationY(for: index, frame: frame, scrollOffset: originOffset, at: now)
            let startY = presentationY ?? restY
            initialMap[index] = startY
            baseOffsetMap[index] = estimatedDelta + (startY - restY)
        }
        self.initialY = initialMap
        self.baseOffsets = baseOffsetMap
        visibleAtOrigin = Set(frames.keys.filter { index in
            guard let frame = frames[index], let y = initialMap[index] else { return false }
            return y < viewportHeight && y + frame.height > 0
        })
    }

    mutating func start(at date: Date, frames: [Int: CGRect], scrollOffset: CGFloat, viewportHeight: CGFloat) {
        let visible = visibleAtOrigin.union(frames.compactMap { index, frame in
            let y = frame.minY + scrollOffset
            return y < viewportHeight && y + frame.height > 0 ? index : nil
        })
        startedAt = date
        guard let first = visible.min(), let last = visible.max() else { return }
        let mounted = frames.keys.sorted()
        let participating = mounted.filter { (first...last).contains($0) }
        let reverse = originOffset < scrollOffset
        let delayStep = reverse ? 0.020 : 0.032
        let originOrder = originIndex.flatMap { participating.firstIndex(of: $0) }
        let settling = springSpec.spring.settlingDuration(target: 1, initialVelocity: 0, epsilon: 0.001)
        let plan = participating.enumerated().compactMap { order, index -> (Int, CGFloat, TimeInterval)? in
            guard let frame = frames[index] else { return nil }
            let startY = initialY[index] ?? frame.minY + originOffset
            let offset = startY - (frame.minY + scrollOffset)
            guard abs(offset) > 0.25 else { return nil }
            let lineOrder = originOrder.map { reverse ? $0 - order : order - $0 }
                ?? (reverse ? participating.count - 1 - order : order)
            let slot = min(max(lineOrder - 1, 0), 6)
            return (index, offset, Double(slot) * delayStep)
        }
        guard let lastDelay = plan.map({ $0.2 }).max() else { return }
        let fullDuration = settling + lastDelay
        duration = min(fullDuration, maximumDuration ?? fullDuration)
        guard duration > 0 else { return }
        let scale = duration / fullDuration
        rows = Dictionary(uniqueKeysWithValues: plan.map { index, offset, delay in
            (index, Row(initialOffset: offset, delay: delay * scale, springSpec: springSpec,
                        settlingDuration: settling * scale, timeScale: 1 / scale, startedAt: date))
        })
    }

    func position(for index: Int) -> DesktopLyricScrollPosition.Phase {
        if startedAt == nil {
            return .preparing(
                initialY: initialY[index],
                originOffset: originOffset,
                baseOffset: baseOffsets[index] ?? estimatedDelta
            )
        }
        return rows[index].map { .moving(animation: $0.animation) } ?? .idle(cancelNudge: 0)
    }

    private func presentationY(for index: Int, frame: CGRect, scrollOffset: CGFloat, at date: Date) -> CGFloat {
        if startedAt == nil { return initialY[index] ?? frame.minY + originOffset }
        return frame.minY + scrollOffset + (rows[index]?.offset(at: date) ?? 0)
    }

    private static func lineChangeSpring(timedWordGap: TimeInterval?) -> SpringSpec {
        guard let timedWordGap else {
            return SpringSpec(stiffness: 155, damping: 22.5)
        }
        let progress = min(max((timedWordGap - 0.15) / 0.55, 0), 1)
        let frequency = 2 * Double.pi / (0.44 + progress * 0.18)
        let dampingRatio = 0.90 - progress * 0.08
        return SpringSpec(stiffness: frequency * frequency, damping: 2 * frequency * dampingRatio)
    }
}

/// Single-branch GPU scroll-cascade modifier: keeps row identity intact across
/// every line advance (zero SwiftUI view teardown) and delegates motion to Core
/// Animation's native 120Hz ProMotion spring engine without per-frame TimelineViews.
struct DesktopLyricScrollPosition: ViewModifier {
    enum Phase {
        case idle(cancelNudge: CGFloat)
        case preparing(initialY: CGFloat?, originOffset: CGFloat, baseOffset: CGFloat)
        case moving(animation: Animation)
    }

    let phase: Phase

    private var springOffset: CGFloat {
        switch phase {
        case .idle(let nudge): return nudge
        case .preparing(_, _, let baseOffset): return baseOffset
        case .moving: return 0
        }
    }

    private var springAnimation: Animation? {
        switch phase {
        case .idle, .preparing: return nil
        case .moving(let animation): return animation
        }
    }

    func body(content: Content) -> some View {
        let currentPhase = phase
        content
            .visualEffect { effect, geometry in
                switch currentPhase {
                case let .preparing(initialY, originOffset, baseOffset):
                    // Compensates the exact frame the native scroll view jumps so
                    // visualEffect + springOffset holds each row locked at startY.
                    let viewportY = geometry.frame(in: .named("appleMusicLyricViewport")).minY
                    let startY = initialY ?? geometry.frame(in: .named("appleMusicLyricContent")).minY + originOffset
                    return effect.offset(y: (startY - viewportY) - baseOffset)
                case .idle, .moving:
                    return effect.offset(y: 0)
                }
            }
            .offset(y: springOffset)
            .animation(springAnimation, value: springOffset)
    }
}
#endif
