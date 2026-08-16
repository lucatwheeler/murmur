import SwiftUI

/// The floating indicator, pared down to its one job: telling you the mic is grabbing
/// your words. While recording it's just a small pill with a waveform riding your voice —
/// no text, no colour shout. Words appear where they belong: at your cursor.
struct BarView: View {
    var phase: DictationController.Phase
    var level: Float

    var body: some View {
        HStack(spacing: 8) {
            leading

            if case .announce(let message) = phase {
                Text(message)
                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            if case .failed(let message) = phase {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: 240, alignment: .leading)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background {
            Capsule(style: .continuous)
                .fill(.ultraThickMaterial)
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(.white.opacity(0.1), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
        }
        .animation(.easeOut(duration: 0.18), value: phase)
        .fixedSize()
    }

    @ViewBuilder
    private var leading: some View {
        switch phase {
        case .recording:
            Waveform(level: level)
                .frame(width: 40, height: 15)
        case .thinking:
            ThinkingDots()
                .frame(width: 40, height: 15)
        case .inserted:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.green)
                .transition(.scale.combined(with: .opacity))
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.orange)
        case .announce, .idle:
            Image(systemName: "mic.fill")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }
}

/// Live input meter. Bars nearest the centre react most, which reads as a voice rather
/// than a level meter. Neutral colour — the movement itself is the signal.
private struct Waveform: View {
    var level: Float

    private let bars = 7

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2.5) {
                ForEach(0..<bars, id: \.self) { i in
                    Capsule()
                        .fill(.primary.opacity(0.75))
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
                        .fill(.secondary)
                        .frame(width: 4.5, height: 4.5)
                        .opacity(0.3 + 0.7 * (0.5 + 0.5 * sin(t * 4 - Double(i) * 0.7)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
