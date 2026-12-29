import SwiftUI

struct RangeSliderView: View {
    let duration: Double
    @Binding var start: Double?
    @Binding var end: Double?

    @State private var draggingHandle: DragHandle? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let l10n = LocalizationStore.shared

    private enum DragHandle {
        case start
        case end
    }

    private var safeDuration: Double { max(0.5, duration) }
    private var minGap: Double { min(safeDuration * 0.25, safeDuration < 5 ? 0.2 : 0.5) }
    private var lower: Double { min(max(0, start ?? 0), safeDuration) }
    private var upper: Double { min(max(lower, end ?? safeDuration), safeDuration) }
    private var span: Double { max(0, upper - lower) }
    private var isTrimmed: Bool { start != nil || end != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(l10n.t("Range", "区间"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(width: 58, alignment: .leading)

                Text("\(URLClassifier.formatDuration(lower)) – \(URLClassifier.formatDuration(upper))")
                    .font(.callout.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(PullclipTheme.sunkenTrack, in: Capsule())

                Text(URLClassifier.formatDuration(span))
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(span > URLClassifier.gifWarnSeconds ? PullclipTheme.warning : .secondary)

                Spacer()

                if isTrimmed {
                    Button(l10n.t("Reset", "重置")) {
                        start = nil
                        end = nil
                    }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(PullclipTheme.brandAccent)
                }
            }

            GeometryReader { geo in
                let handleSize: CGFloat = 18
                let usableWidth = max(1, geo.size.width - handleSize)
                let startFraction = CGFloat(lower / safeDuration)
                let endFraction = CGFloat(upper / safeDuration)
                let startX = startFraction * usableWidth + handleSize / 2
                let endX = endFraction * usableWidth + handleSize / 2

                ZStack(alignment: .leading) {
                    // Track
                    Capsule()
                        .fill(PullclipTheme.sunkenTrack)
                        .frame(height: 6)
                        .padding(.horizontal, handleSize / 2)

                    // Subtle quarter ticks
                    HStack {
                        ForEach(0..<5, id: \.self) { idx in
                            Rectangle()
                                .fill(Color.primary.opacity(0.12))
                                .frame(width: 1, height: idx == 0 || idx == 4 ? 8 : 5)
                            if idx < 4 { Spacer() }
                        }
                    }
                    .padding(.horizontal, handleSize / 2)
                    .allowsHitTesting(false)

                    // Selected span fill
                    Capsule()
                        .fill(PullclipTheme.brandGradient)
                        .frame(width: max(6, endX - startX), height: 6)
                        .offset(x: startX)

                    // Start handle
                    handleView(isDragging: draggingHandle == .start)
                        .position(x: startX, y: geo.size.height / 2)
                        .zIndex(draggingHandle == .start ? 3 : 2)
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    draggingHandle = .start
                                    let pct = min(max(0, (value.location.x - handleSize / 2) / usableWidth), 1)
                                    let raw = Double(pct) * safeDuration
                                    let clamped = min(raw, max(0, upper - minGap))
                                    start = clamped <= 0.08 ? nil : clamped
                                }
                                .onEnded { _ in draggingHandle = nil }
                        )

                    // End handle
                    handleView(isDragging: draggingHandle == .end)
                        .position(x: endX, y: geo.size.height / 2)
                        .zIndex(draggingHandle == .end ? 3 : 2)
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    draggingHandle = .end
                                    let pct = min(max(0, (value.location.x - handleSize / 2) / usableWidth), 1)
                                    let raw = Double(pct) * safeDuration
                                    let clamped = max(raw, min(safeDuration, lower + minGap))
                                    end = clamped >= safeDuration - 0.08 ? nil : clamped
                                }
                                .onEnded { _ in draggingHandle = nil }
                        )
                }
            }
            .frame(height: 28)

            HStack {
                Text("0:00")
                Spacer()
                Text(URLClassifier.formatDuration(safeDuration))
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.tertiary)

            if span > URLClassifier.gifWarnSeconds {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                    Text(l10n.t(
                        "Long GIFs get big — consider a shorter range, smaller size or lower fps.",
                        "较长的 GIF 体积较大，建议缩短区间或降低分辨率/帧率。"
                    ))
                    .font(.caption)
                }
                .foregroundStyle(PullclipTheme.warning)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(PullclipTheme.warning.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
    }

    private func handleView(isDragging: Bool) -> some View {
        Circle()
            .fill(Color.white)
            .frame(width: 18, height: 18)
            .overlay(
                Circle()
                    .strokeBorder(PullclipTheme.brandAccent, lineWidth: isDragging ? 3 : 2.5)
            )
            .shadow(color: Color.black.opacity(isDragging ? 0.28 : 0.18), radius: isDragging ? 5 : 3, x: 0, y: 1)
            .scaleEffect(!reduceMotion && isDragging ? 1.14 : 1.0)
            .animation(.easeOut(duration: 0.12), value: isDragging)
    }
}
