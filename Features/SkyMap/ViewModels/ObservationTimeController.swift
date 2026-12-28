import Foundation
import Observation
import AstronomyEngine

@MainActor @Observable
final class ObservationTimeController {
    enum Mode: Equatable { case live, paused, playing }
    static let speeds = [1, 10, 60, 600, 3600, 86400]
    static let limits: ClosedRange<Date> = {
        let days = AstronomyConstants.supportedJulianDates
        let epoch = AstronomyConstants.unixEpochJulianDate
        let start = Date(timeIntervalSince1970: (days.lowerBound - epoch) * 86400)
        let end = Date(timeIntervalSince1970: (days.upperBound - epoch) * 86400 - 1)
        return start...end
    }()

    private let now: @MainActor () -> Date
    private let clock = ContinuousClock()
    @ObservationIgnored private var anchor: Date
    @ObservationIgnored private var anchorInstant: ContinuousClock.Instant
    @ObservationIgnored var onChange: (() -> Void)?
    private(set) var date: Date
    private(set) var mode: Mode = .live
    private(set) var speed = 60
    private(set) var reverse = false

    init(now: @escaping @MainActor () -> Date) {
        self.now = now
        let initial = Self.clamp(now())
        date = initial
        anchor = initial
        anchorInstant = ContinuousClock().now
    }

    private static func clamp(_ date: Date) -> Date {
        guard date.timeIntervalSince1970.isFinite else { return limits.lowerBound }
        return min(limits.upperBound, max(limits.lowerBound, date))
    }

    var isHistorical: Bool { date < now() }
    var requestedDate: Date {
        if mode == .live { return Self.clamp(now()) }
        guard mode == .playing else { return anchor }
        let elapsed = anchorInstant.duration(to: clock.now).components
        let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        return Self.clamp(anchor.addingTimeInterval(seconds * Double(speed) * (reverse ? -1 : 1)))
    }

    func commit(_ date: Date) { if self.date != date { self.date = date } }

    private func reanchor(_ date: Date) {
        anchor = Self.clamp(date)
        anchorInstant = clock.now
    }

    func seek(_ date: Date) {
        reanchor(date)
        if mode != .paused { mode = .paused }
        onChange?()
    }

    func stepDay(_ direction: Int, timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        if let next = calendar.date(byAdding: .day, value: direction, to: requestedDate) { seek(next) }
    }

    func togglePlayback() {
        reanchor(requestedDate)
        mode = mode == .playing ? .paused : .playing
        onChange?()
    }

    func setSpeed(_ value: Int) {
        guard Self.speeds.contains(value), value != speed else { return }
        reanchor(requestedDate)
        speed = value
        onChange?()
    }

    func setReverse(_ value: Bool) {
        guard reverse != value else { return }
        reanchor(requestedDate)
        reverse = value
        onChange?()
    }

    func returnToNow() {
        mode = .live
        reanchor(now())
        onChange?()
    }

    func pauseIfPlaying() {
        if mode == .playing { togglePlayback() }
    }

    func sample() -> Date {
        let value = requestedDate
        if mode == .playing && (reverse ? value == Self.limits.lowerBound : value == Self.limits.upperBound) {
            reanchor(value)
            mode = .paused
        }
        return value
    }
}
