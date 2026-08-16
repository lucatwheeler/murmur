import SwiftUI

/// The floating pill: a live waveform while you speak, your words as they're recognised,
/// and a brief confirmation once the text lands.
struct BarView: View {
    var phase: DictationController.Phase
    var level: Float
    var preview: String
    var mode: RefineMode

    private var isCompact: Bool { preview.isEmpty && announcement == nil }

    private var announcement: String? {
        if case .announce(let message) = phase { return message }
        return nil
    }

    var body: some View {
        HStack(spacing: 12) {
            leading

            if let announcement {
                Text(announcement)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(.primary)
                    .fixedSize()
            } else if !preview.isEmpty {
                Text(preview)
                    .font(.system(size: 13, weight: .regular, design: .rounded))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .truncationMode(.head)
                    .frame(maxWidth: 360, alignment: .leading)
                    .transition(.opacity.combined(with: .move(edge: .leading)))
            }

            trailing
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background {
            Capsule(style: .continuous)
                .fill(.ultraThickMaterial)
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(borderColor, lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.28), radius: 18, y: 6)
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.78), value: isCompact)
        .animation(.easeOut(duration: 0.18), value: phase)
        .fixedSize()
    }

    // MARK: - Pieces

    @ViewBuilder
    private var leading: some View {
        switch phase {
        case .recording:
            Waveform(level: level, tint: .accentColor)
                .frame(width: 46, height: 20)
        case .thinking:
            ThinkingDots()
                .frame(width: 46, height: 20)
        case .inserted:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.green)
                .transition(.scale.combined(with: .opacity))
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.orange)
        case .announce:
            Image(systemName: "mic.fill")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.accentColor)
        case .idle:
            Image(systemName: "mic.fill")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var trailing: some View {
        switch phase {
        case .recording:
            Text(mode == .verbatim ? "Verbatim" : "esc to cancel")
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

    private var borderColor: Color {
        switch phase {
        case .recording: return .accentColor.opacity(0.35)
        case .failed:    return .orange.opacity(0.35)
        case .inserted:  return .green.opacity(0.3)
        default:         return .white.opacity(0.08)
        }
    }
}

/// Live input meter. Bars nearest the centre react most, which reads as a voice rather
/// than a level meter.
private struct Waveform: View {
    var level: Float
    var tint: Color

    private let bars = 5

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 3) {
                ForEach(0..<bars, id: \.self) { i in
                    Capsule()
                        .fill(tint)
                        .frame(width: 3.5, height: height(for: i, at: t))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func height(for index: Int, at time: TimeInterval) -> CGFloat {
        let centre = Double(bars - 1) / 2
        let distance = abs(Double(index) - centre) / max(centre, 1)
        // Centre bars get the most of the signal; outer bars stay calmer.
        let weight = 1 - distance * 0.55
        // A slow wobble keeps the bar alive during quiet passages.
        let wobble = 0.5 + 0.5 * sin(time * 6 + Double(index) * 1.1)
        let amplitude = Double(max(level, 0.04)) * weight * (0.75 + wobble * 0.25)
        return CGFloat(4 + amplitude * 16)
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
                        .frame(width: 5, height: 5)
                        .opacity(0.35 + 0.65 * (0.5 + 0.5 * sin(t * 4 - Double(i) * 0.7)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
