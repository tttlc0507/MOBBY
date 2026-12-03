// SPDX-License-Identifier: GPL-3.0-only
// Synchronization loop adapted from MeloX NowPlayingLyricSynchronizer.
// See ThirdPartyNotices/MeloX.md for source revision and integration changes.
import Combine
import Foundation

/// One lyric clock drives line focus, overlapping vocals and per-glyph progress.
/// Engine samples replace its anchor; neither SwiftUI nor the scrubber owns time.
@MainActor
final class LyricsCursor: ObservableObject {
    @Published var activeIndex: Int?
    @Published private(set) var activeIndices: Set<Int> = []
    @Published var seekRevision: UInt = 0 {
        didSet { restartTransitions() }
    }

    private var clock = LyricPlaybackClock()
    private var lyrics: ParsedLyrics?
    private var lines: [TimedLyricLine] = []
    private var indicesByID: [String: Int] = [:]
    private var rate: Double = 0
    private var duration: TimeInterval = 0
    private var advanceTime: TimeInterval = 0
    private var focusAdvanceTime: TimeInterval?
    private var timeOffset: TimeInterval = 0
    private var transition: Task<Void, Never>?
    private var lastSample = Date.distantPast

    /// Larger differences are seeks or stalls and take effect at once.
    private static let slewLimit: TimeInterval = 0.12

    private var effectiveFocusAdvanceTime: TimeInterval {
        max(advanceTime, focusAdvanceTime ?? advanceTime)
    }

    var playbackTime: TimeInterval { clock.position(duration: duration) + timeOffset }

    func timeUntilFocus(at lyricTime: TimeInterval) -> TimeInterval? {
        guard rate > 0 else { return nil }
        return (lyricTime - (playbackTime + effectiveFocusAdvanceTime)) / rate
    }

    func synchronize(lyrics: ParsedLyrics?, at time: TimeInterval, playing: Bool,
                     rate: Double = 1, duration: TimeInterval = 0,
                     advanceTime: TimeInterval = 0, focusAdvanceTime: TimeInterval? = nil,
                     timeOffset: TimeInterval = 0, sampledAt date: Date = Date()) {
        guard time.isFinite, timeOffset.isFinite else { return }
        let changed = self.lyrics != lyrics
        let nextRate = playing && rate.isFinite ? max(rate, 0) : 0
        let stateChanged = nextRate != self.rate || advanceTime != self.advanceTime
            || focusAdvanceTime != self.focusAdvanceTime || timeOffset != self.timeOffset
        let previousNextWake = nextWakeTime(at: date)
        if changed {
            self.lyrics = lyrics
            lines = lyrics?.synchronizedLines ?? []
            indicesByID = Dictionary(uniqueKeysWithValues: lines.enumerated().map { ($0.element.id, $0.offset) })
        }
        // The engine reports whole render blocks, so samples jitter around the
        // true position. Snapping to each one stutters the wipe and can bounce
        // focus back across a line boundary; slew small errors, never reversing.
        var anchor = time
        if !changed, timeOffset == self.timeOffset, advanceTime == self.advanceTime,
           focusAdvanceTime == self.focusAdvanceTime,
           nextRate > 0, self.rate > 0 {
            let projected = clock.position(at: date, duration: self.duration)
            let drift = time - projected
            if abs(drift) < Self.slewLimit {
                let elapsed = max(date.timeIntervalSince(lastSample), 0)
                anchor = projected + max(drift * 0.08, -elapsed * self.rate * 0.5)
            }
        }
        lastSample = date
        self.duration = duration
        self.advanceTime = advanceTime
        self.focusAdvanceTime = focusAdvanceTime
        self.timeOffset = timeOffset
        self.rate = nextRate
        clock.reanchor(to: anchor, rate: nextRate, at: date)
        let currentNextWake = publishPosition(at: date)
        if changed || stateChanged || transition == nil
            || previousNextWake != currentNextWake {
            restartTransitions()
        }
    }

    private func nextWakeTime(at date: Date) -> TimeInterval? {
        guard !lines.isEmpty else { return nil }
        let baseTime = clock.position(at: date, duration: duration) + timeOffset
        let activePos = LyricPlaybackTimeline.position(at: baseTime + advanceTime, in: lines)
        let activeWake = activePos.nextTransitionTime.map { $0 - advanceTime }
        let focusLead = effectiveFocusAdvanceTime
        guard focusLead > advanceTime else { return activeWake }
        let focusPos = LyricPlaybackTimeline.position(at: baseTime + focusLead, in: lines)
        let focusWake = focusPos.nextTransitionTime.map { $0 - focusLead }
        return [activeWake, focusWake].compactMap { $0 }.min()
    }

    @discardableResult
    private func publishPosition(at date: Date = Date()) -> TimeInterval? {
        let baseTime = clock.position(at: date, duration: duration) + timeOffset
        let activeTime = baseTime + advanceTime
        let activePosition = LyricPlaybackTimeline.position(at: activeTime, in: lines)
        let focusLead = effectiveFocusAdvanceTime
        let activeWake = activePosition.nextTransitionTime.map { $0 - advanceTime }

        let index: Int?
        var active: Set<Int>
        let nextWake: TimeInterval?

        if focusLead > advanceTime {
            let focusPosition = LyricPlaybackTimeline.position(at: baseTime + focusLead, in: lines)
            index = focusPosition.highlightedLyricID.flatMap { indicesByID[$0] }
            // Keep outgoing lines active until their authored end so final karaoke
            // syllables finish cleanly, while pre-activating the incoming focused line.
            active = Set(activePosition.activeLyricIDs.compactMap { id -> Int? in
                guard let idx = indicesByID[id] else { return nil }
                if idx == index { return idx }
                let line = lines[idx]
                if line.timingKind == .precise, let dur = line.duration, dur > 0, activeTime < line.time + dur {
                    return idx
                }
                return nil
            })
            if let index { active.insert(index) }
            let focusWake = focusPosition.nextTransitionTime.map { $0 - focusLead }
            nextWake = [activeWake, focusWake].compactMap { $0 }.min()
        } else {
            index = activePosition.highlightedLyricID.flatMap { indicesByID[$0] }
            active = Set(activePosition.activeLyricIDs.compactMap { indicesByID[$0] })
            nextWake = activeWake
        }

        if activeIndex != index { activeIndex = index }
        if activeIndices != active { activeIndices = active }
        return nextWake
    }

    private func nextTransitionDelay() -> TimeInterval? {
        guard rate > 0 else { return nil }
        let now = Date()
        guard let nextWake = publishPosition(at: now) else { return nil }
        let baseTime = clock.position(at: now, duration: duration) + timeOffset
        return (nextWake - baseTime) / rate
    }

    private func restartTransitions() {
        transition?.cancel()
        transition = nil
        guard rate > 0, !lines.isEmpty else { return }
        // Schedule the next authored transition, then consult the
        // projected engine clock again. A seek/pause/source change cancels it.
        transition = Task { [weak self] in
            while !Task.isCancelled {
                guard let remaining = self?.nextTransitionDelay() else { return }
                guard remaining > 0 else {
                    await Task.yield()
                    continue
                }
                do { try await Task.sleep(for: .seconds(remaining)) }
                catch { return }
            }
        }
    }

    deinit { transition?.cancel() }
}
