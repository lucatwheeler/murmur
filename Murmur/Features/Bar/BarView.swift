import SwiftUI

/// The floating pill: a live waveform while you speak, your words as they're recognised,
/// and a brief confirmation once the text lands.
///
/// Sized and coloured to be unmistakable at a glance — the whole point is that you can
/// tell whether the mic is live without looking away from what you're writing.
struct BarView: View {
    var phase: DictationController.Phase
    var level: Float
    var preview: String
    var mode: RefineMode

    private var announcement: String? {
        if case .announce(let message) = phase { return message }
        return nil
    }

    private var isRecording: Bool {
        if case .recording = phase { return true }
        return false
    }

    var body: some View {
        HStack(spacing: 13) {
            leading
            label
            trailing
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 13)
        .background {
            ZStack {
                Capsule(style: .continuous)
                    .fill(.ultraThickMaterial)

                // Recording gets a wash of colour so the state reads instantly, even in
                // peripheral vision.
                if isRecording {
                    Capsule(style: .continuous)
                        .fill(accent.opacity(0.16))
                }

                Capsule(style: .continuous)
                    .strokeBorder(borderColor, lineWidth: isRecording ? 2 : 1)
            }
            .shadow(color: .black.opacity(0.3), radius: 20, y: 6)
            .shadow(color: isRecording ? accent.opacity(0.45) : .clear, radius: 22)
        }
        .overlay {
            // A soft halo that breathes while the mic is live.
            if isRecording {
                Capsule(style: .continuous)
                    .strokeBorder(accent.opacity(0.35), lineWidth: 6)
                    .blur(radius: 7)
                    .scaleEffect(pulse)
                    .allowsHitTesting(false)
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.8), value: preview.isEmpty)
        .animation(.easeOut(duration: 0.2), value: phase)
        .fixedSize()
    }

    // MARK: - Pieces

    @ViewBuilder
    private var leading: some View {
        switch phase {
        case .recording:
            Waveform(level: level, tint: accent)
                .frame(width: 54, height: 22)
        case .thinking:
            ThinkingDots()
                .frame(width: 54, height: 22)
        case .inserted:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.green)
                .transition(.scale.combined(with: .opacity))
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.orange)
        case .announce:
            Image(systemName: "mic.fill")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color.accentColor)
        case .idle:
            Image(systemName: "mic.fill")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var label: some View {
        if let announcement {
            Text(announcement)
                .font(.system(size: 13.5, weight: .medium, design: .rounded))
                .foregroundStyle(.primary)
                .fixedSize()
        } else if isRecording || phase == .thinking {
            // One fixed-width container for the whole live session. Letting the pill
            // resize as words stream in made it jitter and re-centre thirty times a
            // second; a constant frame keeps it rock still.
            ZStack(alignment: .leading) {
                if preview.isEmpty {
                    Text(isRecording ? "Listening…" : "Transcribing…")
                        .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(isRecording ? accent : .secondary)
                } else {
                    Text(preview)
                        .font(.system(size: 13.5, weight: .regular, design: .rounded))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .truncationMode(.head)
                }
            }
            .frame(width: 380, height: 36, alignment: .leading)
        }
    }

    @ViewBuilder
    private var trailing: some View {
        switch phase {
        case .recording:
            Text(mode == .verbatim ? "verbatim · esc" : "esc to cancel")
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .foregroundStyle(.tertiary)
        case .failed(let message):
            Text(message)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .frame(maxWidth: 260, alignment: .leading)
        default:
            EmptyView()
        }
    }

    // MARK: - Style

    /// Recording uses red rather than the system accent: it's the universal "live mic"
    /// signal, and it survives whatever accent colour the user has chosen.
    private var accent: Color { .red }

    private var borderColor: Color {
        switch phase {
        case .recording: return accent.opacity(0.7)
        case .failed:    return .orange.opacity(0.4)
        case .inserted:  return .green.opacity(0.4)
        case .announce:  return Color.accentColor.opacity(0.35)
        default:         return .white.opacity(0.1)
        }
    }

    private var pulse: CGFloat {
        // Driven by the input level so the halo swells as you speak.
        1.0 + CGFloat(min(level, 1)) * 0.05
    }
}

/// Live input meter. Bars nearest the centre react most, which reads as a voice rather
/// than a level meter.
private struct Waveform: View {
    var level: Float
    var tint: Color

    private let bars = 6

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 3.5) {
                ForEach(0..<bars, id: \.self) { i in
                    Capsule()
                        .fill(tint)
                        .frame(width: 4, height: height(for: i, at: t))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func height(for index: Int, at time: TimeInterval) -> CGFloat {
        let centre = Double(bars - 1) / 2
        let distance = abs(Double(index) - centre) / max(centre, 1)
        // Centre bars get the most of the signal; outer bars stay calmer.
        let weight = 1 - distance * 0.5
        // A slow wobble keeps the bar alive during quiet passages.
        let wobble = 0.5 + 0.5 * sin(time * 6.5 + Double(index) * 1.1)
        let amplitude = Double(max(level, 0.05)) * weight * (0.7 + wobble * 0.3)
        return CGFloat(5 + amplitude * 17)
    }
}

/// Three dots cycling while the transcript is finalised and cleaned.
private struct ThinkingDots: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 4.5) {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .fill(.secondary)
                        .frame(width: 5.5, height: 5.5)
                        .opacity(0.3 + 0.7 * (0.5 + 0.5 * sin(t * 4 - Double(i) * 0.7)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
