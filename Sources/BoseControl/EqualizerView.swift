import SwiftUI

struct EqualizerView: View {
    @ObservedObject var manager: BoseBluetoothManager

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Preset").foregroundStyle(.secondary)
                Spacer()
                let presetID = manager.equalizer.matchingPresetID
                Menu(EqualizerState.presets.first(where: { $0.id == presetID })?.name ?? "Custom") {
                    ForEach(EqualizerState.presets) { preset in
                        Button {
                            manager.applyEQPreset(preset)
                        } label: {
                            if preset.id == presetID {
                                Label(preset.name, systemImage: "checkmark")
                            } else {
                                Text(preset.name)
                            }
                        }
                    }
                }
                .fixedSize()
                .accessibilityLabel("Equalizer preset")
            }

            EQCurvePreview(
                bass: manager.equalizer.bass,
                mid: manager.equalizer.mid,
                treble: manager.equalizer.treble,
                minGain: manager.equalizer.minGain,
                maxGain: manager.equalizer.maxGain
            )
            .frame(height: 40)
            .accessibilityHidden(true)

            // 3-Band Sliders
            VStack(spacing: 8) {
                EQBandSlider(
                    title: "Bass",
                    value: manager.equalizer.bass,
                    minVal: manager.equalizer.minGain,
                    maxVal: manager.equalizer.maxGain
                ) { newVal in
                    manager.setEqualizerBand(band: 0, value: newVal)
                }

                EQBandSlider(
                    title: "Mid",
                    value: manager.equalizer.mid,
                    minVal: manager.equalizer.minGain,
                    maxVal: manager.equalizer.maxGain
                ) { newVal in
                    manager.setEqualizerBand(band: 1, value: newVal)
                }

                EQBandSlider(
                    title: "Treble",
                    value: manager.equalizer.treble,
                    minVal: manager.equalizer.minGain,
                    maxVal: manager.equalizer.maxGain
                ) { newVal in
                    manager.setEqualizerBand(band: 2, value: newVal)
                }
            }
        }
        .padding(.horizontal, 3)
    }
}

private struct EQBandSlider: View {
    let title: String
    let value: Int
    let minVal: Int
    let maxVal: Int
    let onChange: (Int) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .frame(width: 44, alignment: .leading)

            Slider(
                value: Binding(
                    get: { Double(value) },
                    set: { onChange(Int($0.rounded())) }
                ),
                in: Double(minVal)...Double(maxVal),
                step: 1
            )
            .controlSize(.small)
            .accessibilityLabel(title)
            .accessibilityValue("\(value) decibels")

            Text(value > 0 ? "+\(value)" : "\(value)")
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(value == 0 ? .secondary : Color.blue)
                .frame(width: 30, alignment: .trailing)
        }
    }
}

private struct EQCurvePreview: View {
    let bass: Int
    let mid: Int
    let treble: Int
    let minGain: Int
    let maxGain: Int

    private func yFor(_ db: Int, height: CGFloat) -> CGFloat {
        let midY = height / 2.0
        let scale = CGFloat(max(abs(minGain), abs(maxGain), 1))
        let norm = CGFloat(db) / scale
        return midY - norm * (height * 0.38)
    }

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            let midY = h / 2.0

            let p0 = CGPoint(x: 6, y: yFor(bass, height: h))
            let p1 = CGPoint(x: w * 0.22, y: yFor(bass, height: h))
            let p2 = CGPoint(x: w * 0.50, y: yFor(mid, height: h))
            let p3 = CGPoint(x: w * 0.78, y: yFor(treble, height: h))
            let p4 = CGPoint(x: w - 6, y: yFor(treble, height: h))

            // Zero-dB dashed reference line
            var zeroLine = Path()
            zeroLine.move(to: CGPoint(x: 0, y: midY))
            zeroLine.addLine(to: CGPoint(x: w, y: midY))
            context.stroke(
                zeroLine,
                with: .color(Color.primary.opacity(0.14)),
                style: StrokeStyle(lineWidth: 1, dash: [3, 3])
            )

            // Smooth EQ curve
            var curve = Path()
            curve.move(to: p0)
            curve.addLine(to: p1)
            curve.addCurve(
                to: p2,
                control1: CGPoint(x: w * 0.34, y: p1.y),
                control2: CGPoint(x: w * 0.38, y: p2.y)
            )
            curve.addCurve(
                to: p3,
                control1: CGPoint(x: w * 0.62, y: p2.y),
                control2: CGPoint(x: w * 0.66, y: p3.y)
            )
            curve.addLine(to: p4)

            context.stroke(
                curve,
                with: .color(.blue),
                style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
            )

            // Band control dots
            for pt in [p1, p2, p3] {
                let rect = CGRect(x: pt.x - 3, y: pt.y - 3, width: 6, height: 6)
                context.fill(Path(ellipseIn: rect), with: .color(.blue))
            }
        }
        .padding(.horizontal, 4)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
    }
}
