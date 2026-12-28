import SwiftUI
import UIKit

struct ObservationTimeLabel: View {
    let time: ObservationTimeController
    let zone: TimeZone

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(time.date, format: Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: zone))
                .font(.caption.monospacedDigit())
            if time.mode != .live {
                Text(time.mode == .playing ? LocalizedStringKey("Time playback") : LocalizedStringKey("Paused observation"))
                    .font(.caption2)
            }
        }
        .foregroundStyle(AppColors.secondaryText)
    }
}

struct TimeTravelPanel: View {
    let time: ObservationTimeController
    let zone: TimeZone
    @State private var showsPicker = false
    @State private var pickerDate = Date()

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(time.date, format: Date.FormatStyle(date: .abbreviated, time: .standard, timeZone: zone))
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .lineLimit(2)
                    HStack(spacing: 5) {
                        Text(modeTitle)
                        if time.mode != .live { Text(time.isHistorical ? LocalizedStringKey("Historical") : LocalizedStringKey("Future")) }
                        Text(zone.abbreviation(for: time.date) ?? zone.identifier)
                    }.font(.caption2).foregroundStyle(AppColors.secondaryText).lineLimit(2)
                }
                Spacer()
                Button("Now", action: time.returnToNow)
                    .font(.subheadline.weight(.semibold))
                    .disabled(time.mode == .live)
                Button { time.pauseIfPlaying(); pickerDate = time.requestedDate; showsPicker = true } label: { Image(systemName: "calendar") }
                    .accessibilityLabel("Choose date and time")
                    .popover(isPresented: $showsPicker) {
                        VStack {
                            DatePicker("Observation date and time", selection: $pickerDate, in: ObservationTimeController.limits)
                            .environment(\.timeZone, zone)
                            .onChange(of: pickerDate) { _, date in time.seek(date) }
                            Button("Done") { showsPicker = false }
                        }.padding().presentationCompactAdaptation(.sheet)
                    }
            }
            TimelineRuler(time: time, zone: zone)
                .frame(height: 48)
                .accessibilityLabel("Time ruler")
                .accessibilityValue(Text(time.date, format: Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: zone)))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: time.seek(time.requestedDate.addingTimeInterval(3600))
                    case .decrement: time.seek(time.requestedDate.addingTimeInterval(-3600))
                    @unknown default: break
                    }
                }
            HStack(spacing: 8) {
                Button { time.stepDay(-1, timeZone: zone) } label: { Image(systemName: "backward.end") }
                    .accessibilityLabel("Previous day")
                Button { time.setReverse(!time.reverse) } label: {
                    Image(systemName: time.reverse ? "arrow.left.circle.fill" : "arrow.right.circle.fill")
                }.accessibilityLabel(time.reverse ? Text("Reverse playback") : Text("Forward playback"))
                Button(action: time.togglePlayback) {
                    Image(systemName: time.mode == .playing ? "pause.fill" : "play.fill")
                }.accessibilityLabel(time.mode == .playing ? Text("Pause") : Text("Play"))
                Menu {
                    ForEach(ObservationTimeController.speeds, id: \.self) { speed in
                        Button { time.setSpeed(speed) } label: {
                            if time.speed == speed { Label("\(speed)×", systemImage: "checkmark") }
                            else { Text("\(speed)×") }
                        }
                    }
                } label: { Text("\(time.speed)×").monospacedDigit() }
                    .accessibilityLabel("Playback speed")
                Button { time.stepDay(1, timeZone: zone) } label: { Image(systemName: "forward.end") }
                    .accessibilityLabel("Next day")
            }
            .font(.body.weight(.medium))
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(12)
        .appGlassSurface()
    }

    private var modeTitle: LocalizedStringKey {
        switch time.mode {
        case .live: "Live"
        case .paused: "Paused"
        case .playing: "Playing"
        }
    }
}

/// A relative scroll surface avoids representing two centuries as a giant UIKit content size.
private struct TimelineRuler: UIViewRepresentable {
    let time: ObservationTimeController
    let zone: TimeZone
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeUIView(context: Context) -> TimeRulerView {
        TimeRulerView(time: time)
    }

    func updateUIView(_ view: TimeRulerView, context: Context) {
        view.reduceMotion = reduceMotion
        view.update(date: time.date, zone: zone)
    }

    static func dismantleUIView(_ view: TimeRulerView, coordinator: ()) {
        view.delegate = nil
        view.setContentOffset(view.contentOffset, animated: false)
    }
}

@MainActor
private final class TimeRulerView: UIScrollView, UIScrollViewDelegate {
    private let time: ObservationTimeController
    private let ticks = TimeRulerTicks()
    private let centerMark = UIView()
    private let span: CGFloat = 24000
    private let secondsPerPoint: Double = 60
    private var anchor: Date
    var reduceMotion = false
    private var interacting = false
    private var resetting = false
    private var previousWidth: CGFloat = 0
    private var lastSubmission = ContinuousClock().now

    init(time: ObservationTimeController) {
        self.time = time
        anchor = time.date
        super.init(frame: .zero)
        delegate = self
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        alwaysBounceHorizontal = false
        bounces = false
        decelerationRate = .fast
        ticks.anchor = anchor
        ticks.backgroundColor = .clear
        ticks.isUserInteractionEnabled = false
        ticks.isAccessibilityElement = false
        addSubview(ticks)
        centerMark.backgroundColor = UIColor.systemBlue
        centerMark.isUserInteractionEnabled = false
        addSubview(centerMark)
    }

    required init?(coder: NSCoder) { nil }

    private var centerOffset: CGFloat { (span - bounds.width) / 2 }

    override func layoutSubviews() {
        super.layoutSubviews()
        if contentSize.width != span || contentSize.height != bounds.height || previousWidth != bounds.width {
            let previousCenter = (span - previousWidth) / 2
            let relative = contentOffset.x - previousCenter
            previousWidth = bounds.width
            resetting = true
            contentSize = CGSize(width: span, height: bounds.height)
            // Preserve the represented time across viewport changes.
            setContentOffset(CGPoint(x: centerOffset + (interacting ? relative : 0), y: 0), animated: false)
            resetting = false
        }
        centerMark.frame = CGRect(x: contentOffset.x + bounds.width/2 - 1, y: 0, width: 2, height: bounds.height)
        ticks.frame = CGRect(x: contentOffset.x, y: 0, width: bounds.width, height: bounds.height)
        ticks.span = span
        ticks.visibleOrigin = contentOffset.x
        ticks.visibleWidth = bounds.width
        ticks.setNeedsDisplay()
    }

    func update(date: Date, zone: TimeZone) {
        let zoneChanged = ticks.zone != zone
        ticks.zone = zone
        if zoneChanged { ticks.setNeedsDisplay() }
        guard !interacting else { return }
        if time.mode == .paused && date != time.requestedDate { return }
        guard anchor != date || zoneChanged else { return }
        anchor = date
        ticks.anchor = date
        recenter()
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        interacting = true
        let visibleDate = anchor.addingTimeInterval(Double(contentOffset.x - centerOffset) * secondsPerPoint)
        time.seek(visibleDate)
        ticks.anchor = anchor
        lastSubmission = ContinuousClock().now
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard interacting, !resetting else { return }
        let now = ContinuousClock().now
        guard lastSubmission.duration(to: now) >= .milliseconds(100) else { return }
        lastSubmission = now
        submit()
    }

    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        if reduceMotion { targetContentOffset.pointee = contentOffset }
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { finish() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { finish() }

    private func submit() {
        time.seek(anchor.addingTimeInterval(Double(contentOffset.x - centerOffset) * secondsPerPoint))
    }

    private func finish() {
        guard interacting else { return }
        submit()
        interacting = false
        anchor = time.requestedDate
        ticks.anchor = anchor
        recenter()
    }

    private func recenter() {
        guard bounds.width > 0 else { return }
        resetting = true
        setContentOffset(CGPoint(x: centerOffset, y: 0), animated: false)
        resetting = false
        setNeedsLayout()
    }
}

@MainActor
private final class TimeRulerTicks: UIView {
    var anchor = Date()
    var zone: TimeZone = .gmt
    var span: CGFloat = 24000
    var visibleOrigin: CGFloat = 0
    var visibleWidth: CGFloat = 0
    private let formatter = DateFormatter()
    private let font = UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext(), visibleWidth > 0 else { return }
        // 15-minute minor ticks, hourly labels; fixed spacing in absolute time across DST.
        let center = span / 2
        let start = anchor.timeIntervalSince1970 + Double(visibleOrigin - center) * 60
        let end = start + Double(visibleWidth) * 60
        let first = Int(floor(start / 900))
        let last = Int(ceil(end / 900))
        formatter.timeZone = zone
        formatter.setLocalizedDateFormatFromTemplate("jmm")
        for tick in first...last {
            let instant = Double(tick) * 900
            let x = center + CGFloat((instant - anchor.timeIntervalSince1970) / 60) - visibleOrigin
            let major = tick.isMultiple(of: 4)
            context.setStrokeColor(UIColor.white.withAlphaComponent(major ? 0.7 : 0.3).cgColor)
            context.move(to: CGPoint(x: x, y: 0))
            context.addLine(to: CGPoint(x: x, y: major ? 17 : 8))
            context.strokePath()
            if major {
                let text = formatter.string(from: Date(timeIntervalSince1970: instant)) as NSString
                let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white]
                let size = text.size(withAttributes: attributes)
                text.draw(at: CGPoint(x: x - size.width/2, y: 21), withAttributes: attributes)
            }
        }
    }
}
