import AppKit
import SwiftUI

/// Shared card chrome used by the dashboard sections.
struct CardBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(16)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor), lineWidth: 1))
    }
}

extension View {
    func card() -> some View { modifier(CardBackground()) }
}

/// A circular gauge for a 0...1 value with an optional threshold tick.
struct RingGauge: View {
    let value: Double?
    let color: Color
    let title: String
    let valueText: String
    var detail: String?
    var threshold: Double?

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .stroke(Color(nsColor: .separatorColor).opacity(0.35), lineWidth: 9)
                Circle()
                    .trim(from: 0, to: min(1, max(0, value ?? 0)))
                    .stroke(color, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if let threshold {
                    Rectangle()
                        .fill(Color.red)
                        .frame(width: 2, height: 13)
                        .offset(y: -38)
                        .rotationEffect(.degrees(360 * threshold))
                        .help("阈值 \(Int((threshold * 100).rounded()))%")
                }
                VStack(spacing: 1) {
                    Text(valueText)
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                    if value == nil {
                        Text("未提供").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 10)
            }
            .frame(width: 84, height: 84)
            VStack(spacing: 2) {
                Text(title).font(.caption.weight(.semibold))
                if let detail {
                    Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) \(valueText)")
    }
}

/// A horizontal scale with colored zones and a marker for the current value.
struct ZoneScale: View {
    struct Zone {
        let upTo: Double
        let color: Color
    }

    let value: Double?
    let range: ClosedRange<Double>
    let zones: [Zone]
    let ticks: [(Double, String)]
    var logarithmic = false

    private func position(_ raw: Double, width: CGFloat) -> CGFloat {
        let clamped = min(range.upperBound, max(range.lowerBound, raw))
        let fraction: Double
        if logarithmic {
            fraction = (log10(clamped) - log10(range.lowerBound)) / (log10(range.upperBound) - log10(range.lowerBound))
        } else {
            fraction = (clamped - range.lowerBound) / (range.upperBound - range.lowerBound)
        }
        return width * fraction
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(Array(zones.enumerated()), id: \.offset) { index, zone in
                        let start = index == 0 ? range.lowerBound : zones[index - 1].upTo
                        Rectangle()
                            .fill(zone.color.opacity(0.35))
                            .frame(width: max(0, position(zone.upTo, width: width) - position(start, width: width)))
                    }
                }
                .frame(height: 10)
                .clipShape(RoundedRectangle(cornerRadius: 3))

                ForEach(Array(ticks.enumerated()), id: \.offset) { _, tick in
                    let x = position(tick.0, width: width)
                    Rectangle().fill(Color.secondary.opacity(0.5)).frame(width: 1, height: 14).offset(x: x, y: -2)
                    Text(tick.1)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .offset(x: min(max(0, x - 14), width - 30), y: 16)
                }

                if let value {
                    let x = position(value, width: width)
                    Image(systemName: "arrowtriangle.down.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.primary)
                        .offset(x: x - 5.5, y: -13)
                }
            }
        }
        .frame(height: 32)
        .padding(.top, 12)
    }
}

/// Two values shown as proportions of one bar, e.g. read vs. written.
struct SplitBar: View {
    let leftLabel: String
    let leftValue: Double
    let leftText: String
    let leftColor: Color
    let rightLabel: String
    let rightValue: Double
    let rightText: String
    let rightColor: Color

    var body: some View {
        let total = leftValue + rightValue
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { proxy in
                HStack(spacing: 2) {
                    if total > 0 {
                        Rectangle().fill(leftColor).frame(width: max(2, proxy.size.width * leftValue / total))
                        Rectangle().fill(rightColor)
                    } else {
                        Rectangle().fill(Color(nsColor: .separatorColor).opacity(0.4))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 3))
            }
            .frame(height: 10)
            HStack {
                LegendDot(color: leftColor, text: "\(leftLabel) \(leftText)" + percent(leftValue, total))
                Spacer()
                LegendDot(color: rightColor, text: "\(rightLabel) \(rightText)" + percent(rightValue, total))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func percent(_ value: Double, _ total: Double) -> String {
        total > 0 ? String(format: " · %.0f%%", value / total * 100) : ""
    }
}

/// Labeled horizontal bars sharing one scale, for comparing a handful of values.
struct ComparisonBars: View {
    struct Item: Identifiable {
        let id = UUID()
        let label: String
        let value: Double
        let text: String
        let color: Color
    }

    let items: [Item]

    var body: some View {
        let peak = max(items.map(\.value).max() ?? 0, .leastNonzeroMagnitude)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(items) { item in
                HStack(spacing: 10) {
                    Text(item.label)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 72, alignment: .leading)
                    GeometryReader { proxy in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(item.color)
                            .frame(width: max(2, proxy.size.width * item.value / peak))
                    }
                    .frame(height: 8)
                    Text(item.text)
                        .font(.caption.monospacedDigit())
                        .frame(width: 90, alignment: .trailing)
                }
            }
        }
    }
}

/// A capacity bar split into one segment per volume plus free space.
struct SegmentedCapacityBar: View {
    struct Segment: Identifiable {
        let id: String
        let label: String
        let bytes: Int64
        let color: Color
    }

    let segments: [Segment]
    let total: Int64

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { proxy in
                HStack(spacing: 1) {
                    ForEach(segments) { segment in
                        Rectangle()
                            .fill(segment.color)
                            .frame(width: max(2, proxy.size.width * Double(segment.bytes) / Double(max(total, 1))))
                            .help("\(segment.label) · \(ByteCountFormatter.string(fromByteCount: segment.bytes, countStyle: .file))")
                    }
                    Rectangle().fill(Color(nsColor: .separatorColor).opacity(0.45))
                }
                .clipShape(RoundedRectangle(cornerRadius: 3))
            }
            .frame(height: 12)
            FlowingLegend(items: segments.map {
                ($0.color, "\($0.label) \(ByteCountFormatter.string(fromByteCount: $0.bytes, countStyle: .file))")
            })
        }
    }
}

/// A simple line chart for a short series of samples.
struct SeriesChart: View {
    let values: [Double]
    let color: Color
    let valueText: (Double) -> String
    var fixedRange: ClosedRange<Double>?

    var body: some View {
        GeometryReader { proxy in
            let low = fixedRange?.lowerBound ?? ((values.min() ?? 0) - 2)
            let high = fixedRange?.upperBound ?? ((values.max() ?? 1) + 2)
            let span = max(high - low, 1)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 4).fill(Color(nsColor: .separatorColor).opacity(0.18))
                if values.count > 1 {
                    Path { path in
                        for (index, value) in values.enumerated() {
                            let x = proxy.size.width * Double(index) / Double(values.count - 1)
                            let y = proxy.size.height - 4 - (proxy.size.height - 8) * (value - low) / span
                            if index == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                        }
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: 1.8, lineJoin: .round))
                    HStack {
                        Text("最高 \(valueText(values.max() ?? 0)) · 最低 \(valueText(values.min() ?? 0))")
                        Spacer()
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(4)
                } else {
                    Text(values.isEmpty ? "暂无数据" : "正在记录，下次刷新后显示曲线…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }
}
