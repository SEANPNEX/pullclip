import SwiftUI

struct RangeSliderView: View {
    let duration: Double
    @Binding var start: Double?
    @Binding var end: Double?

    private let l10n = LocalizationStore.shared

    private var lower: Double { start ?? 0 }
    private var upper: Double { end ?? duration }
    private var span: Double { max(0, upper - lower) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(l10n.t("Range", "区间"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(width: 58, alignment: .leading)
                Text("\(URLClassifier.formatDuration(lower)) – \(URLClassifier.formatDuration(upper))")
                    .font(.callout.monospacedDigit().weight(.medium))
                Spacer()
                Text(URLClassifier.formatDuration(span))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.t("Start", "开始")).font(.caption2).foregroundStyle(.secondary)
                    Slider(
                        value: Binding(
                            get: { lower },
                            set: { val in
                                let clamped = min(val, max(0, upper - 0.5))
                                start = clamped <= 0.05 ? nil : clamped
                            }
                        ),
                        in: 0...max(0.5, duration)
                    )
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.t("End", "结束")).font(.caption2).foregroundStyle(.secondary)
                    Slider(
                        value: Binding(
                            get: { upper },
                            set: { val in
                                let clamped = max(val, min(duration, lower + 0.5))
                                end = clamped >= duration - 0.05 ? nil : clamped
                            }
                        ),
                        in: 0...max(0.5, duration)
                    )
                }
            }

            if span > URLClassifier.gifWarnSeconds {
                Text(l10n.t(
                    "Long GIFs get big — consider a shorter range, smaller size or lower fps.",
                    "较长的 GIF 体积较大，建议缩短区间或降低分辨率/帧率。"
                ))
                .font(.caption)
                .foregroundStyle(.orange)
            }
        }
    }
}
