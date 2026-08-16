import SwiftUI

/// The floating indicator: a black pill with a white waveform riding your voice.
///
/// Dark on purpose — it needs contrast against mostly-white screens, and the voice bars
/// are the information, so *they* get the brightness. While recording it shows elapsed
/// time and, when double-tapped open, a lock badge so you know a tap (not a release)
/// ends the take.
struct BarView: View {
    var phase: DictationController.Phase
    var level: Float
    var isLatched: Bool
    var recordingStarted: Date?
    /// Non-nil while a meeting is being transcribed in the background.
    var meetingName: String?

    var body: some View {
        HStack(spacing: 9) {
            content
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background {
            Capsule(style: .continuous)
                .fill(Color.black.opacity(0.88))
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(.white.opacity(0.14), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.35), radius: 10, y: 3)
        }
        .environment(\.colorScheme, .dark)
        .animation(.easeOut(duration: 0.18), value: phase)
        .fixedSize()
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .recording:
            Waveform(level: level)
                .frame(width: 42, height: 16)
            if let recordingStarted {
                ElapsedTime(since: recordingStarted)
            }
            if isLatched {
                Image(systemName: "lock.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.65))
                    .transition(.scale.combined(with: .opacity))
            }

        case .thinking:
            ThinkingDots()
                .frame(width: 42, height: 16)

        case .inserted:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.green)
                .transition(.scale.combined(with: .opacity))

        case .failed(let message):
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(2)
                .frame(maxWidth: 240, alignment: .leading)

        case .announce(let message):
            Image(systemName: "mic.fill")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.8))
            Text(message)
                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize()

        case .idle:
            if let meetingName {
                // Quiet ambient state: the meeting is being transcribed in the background.
                Waveform(level: level)
                    .frame(width: 42, height: 16)
                Text(meetingName)
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.6))
            } else {
                Image(systemName: "mic.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
    }
}

/// mm:ss, updated once a second. Monospaced digits so the pill doesn't wobble.
private struct ElapsedTime: View {
    let since: Date

    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { timeline in
            let s = max(0, Int(timeline.date.timeIntervalSince(since)))
            Text(String(format: "%d:%02d", s / 60, s % 60))
                .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(.white.opacity(0.7))
        }
    }
}

/// Live input meter, white on the black pill. Bars nearest the centre react most,
/// which reads as a voice rather than a level meter.
private struct Waveform: View {
    var level: Float

    private let bars = 7

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2.5) {
                ForEach(0..<bars, id: \.self) { i in
                    Capsule()
                        .fill(.white)
                        .frame(width: 2.5, height: height(for: i, at: t))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func height(for index: Int, at time: TimeInterval) -> CGFloat {
        let centre = Double(bars - 1) / 2
        let distance = abs(Double(index) - centre) / max(centre, 1)
        let weight = 1 - distance * 0.5
        let wobble = 0.5 + 0.5 * sin(time * 6.5 + Double(index) * 1.1)
        let amplitude = Double(max(level, 0.06)) * weight * (0.75 + wobble * 0.25)
        return CGFloat(2.5 + amplitude * 12)
    }
}

/// Three dots cycling while the transcript is finalised and cleaned.
private struct ThinkingDots: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .fill(.white.opacity(0.8))
                        .frame(width: 4.5, height: 4.5)
                        .opacity(0.3 + 0.7 * (0.5 + 0.5 * sin(t * 4 - Double(i) * 0.7)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
