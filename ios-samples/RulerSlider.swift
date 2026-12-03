import SwiftUI

/// A horizontal draggable ruler, similar to the weight picker in PlateScan.
/// Ticks scroll under a fixed center marker as the user drags. Releasing
/// with speed keeps coasting with decelerating inertia — same idea as a
/// native wheel Picker's momentum scroll — and always settles exactly on a
/// `snapIncrement` boundary, so a value never gets stuck mid-way between two
/// digits (the previous version could rest on any continuous value, which
/// left the rolling-digit display permanently blurred instead of resolving).
struct RulerSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var shadeFromStart: Bool = false
    var snapIncrement: Double = 0.1

    // pixelsPerUnit is pixels per whole 1.0 value unit; ticks are drawn every
    // 0.1 (tickIncrement), so each tick is pixelsPerUnit/10 apart. Bumped up
    // from the old whole-number-only 14 so the 0.1 ticks stay legibly spaced
    // — the ruler is correspondingly ~6x longer end to end to fit them.
    private let pixelsPerUnit: CGFloat = 80
    private let tickIncrement: Double = 0.1
    private let minorHeight: CGFloat = 14
    private let mediumHeight: CGFloat = 26
    private let majorHeight: CGFloat = 40

    @State private var dragStartValue: Double? = nil
    @State private var lastHapticUnit: Int? = nil
    @State private var lastSampleValue: Double? = nil
    @State private var lastSampleTime: Date? = nil
    @State private var smoothedVelocity: Double = 0
    @State private var decayTask: Task<Void, Never>? = nil

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let center = width / 2
            let pixelsPerTick = pixelsPerUnit * CGFloat(tickIncrement)
            let sideCount = Int(width / pixelsPerTick) + 2

            ZStack {
                if shadeFromStart {
                    let shadeWidth = center + CGFloat(value - range.lowerBound) * pixelsPerUnit
                    LinearGradient(
                        colors: [Theme.bubbleBackground, Theme.ink.opacity(0.15)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: max(0, min(shadeWidth, width)), height: 90)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .mask(Rectangle().frame(height: 90))
                }

                Canvas { context, size in
                    let base = (value / tickIncrement).rounded(.down) * tickIncrement
                    for i in -sideCount...sideCount {
                        let tickValue = base + Double(i) * tickIncrement
                        guard range.contains(tickValue) else { continue }
                        let offset = (tickValue - value) * Double(pixelsPerUnit)
                        let x = center + CGFloat(offset)
                        guard x > -4, x < width + 4 else { continue }

                        // Snap to the nearest tenth as an integer count to
                        // avoid floating-point drift when checking "is this
                        // a whole number" / "is this a multiple of 5".
                        let tenths = Int((tickValue / tickIncrement).rounded())
                        let isWhole = tenths % 10 == 0
                        let isMajor = isWhole && (tenths / 10) % 5 == 0

                        let h = isMajor ? majorHeight : (isWhole ? mediumHeight : minorHeight)
                        let opacity = isMajor ? 0.75 : (isWhole ? 0.5 : 0.25)
                        let lineWidth: CGFloat = isMajor ? 2 : (isWhole ? 1.6 : 1)

                        var path = Path()
                        path.move(to: CGPoint(x: x, y: (90 - h) / 2))
                        path.addLine(to: CGPoint(x: x, y: (90 - h) / 2 + h))
                        context.stroke(
                            path,
                            with: .color(Theme.ink.opacity(opacity)),
                            lineWidth: lineWidth
                        )
                    }
                }
                .frame(height: 90)

                // Fixed center marker
                RoundedRectangle(cornerRadius: 2)
                    .fill(Theme.ink)
                    .frame(width: 3, height: 60)
            }
            .frame(width: width, height: 90)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        decayTask?.cancel()
                        decayTask = nil
                        if dragStartValue == nil {
                            dragStartValue = value
                            lastHapticUnit = Int((value / tickIncrement).rounded())
                            lastSampleValue = value
                            lastSampleTime = Date()
                            smoothedVelocity = 0
                        }
                        let delta = Double(g.translation.width) / Double(pixelsPerUnit)
                        let newValue = (dragStartValue ?? value) - delta
                        let clamped = min(max(newValue, range.lowerBound), range.upperBound)
                        // Wrapped in a short interactive spring so the number
                        // readout's .numericText() transition gets a real
                        // animated change to roll through — a bare assignment
                        // would just snap the digits with no transition at
                        // all. The spring is tuned short enough that the
                        // ruler ticks still feel like they're tracking the
                        // finger directly rather than lagging behind it.
                        withAnimation(.interactiveSpring(response: 0.15, dampingFraction: 0.86)) {
                            value = clamped
                        }

                        let now = Date()
                        if let lastValue = lastSampleValue, let lastTime = lastSampleTime {
                            let dt = now.timeIntervalSince(lastTime)
                            if dt > 0.001 {
                                let instantVelocity = (clamped - lastValue) / dt
                                smoothedVelocity = smoothedVelocity * 0.7 + instantVelocity * 0.3
                            }
                        }
                        lastSampleValue = clamped
                        lastSampleTime = now

                        let currentUnit = Int((value / tickIncrement).rounded())
                        if currentUnit != lastHapticUnit {
                            lastHapticUnit = currentUnit
                            Haptics.tick()
                        }
                    }
                    .onEnded { _ in
                        dragStartValue = nil
                        startInertia(initialVelocity: smoothedVelocity)
                    }
            )
        }
        .frame(height: 90)
        .onDisappear {
            decayTask?.cancel()
        }
    }

    private func startInertia(initialVelocity: Double) {
        decayTask?.cancel()
        decayTask = Task { @MainActor in
            var velocity = initialVelocity
            let frameSeconds = 1.0 / 60.0
            // Closer to 1 = slower decay = longer coast. 0.94 stopped in
            // under a second; 0.978 keeps meaningful speed for ~2-3s,
            // matching a heavier, more physical flick.
            let decayFactor = 0.978
            let minVelocity = 0.6

            while abs(velocity) > minVelocity {
                try? await Task.sleep(nanoseconds: 16_000_000)
                if Task.isCancelled { return }

                var newValue = value + velocity * frameSeconds
                var hitBound = false
                if newValue <= range.lowerBound || newValue >= range.upperBound {
                    newValue = min(max(newValue, range.lowerBound), range.upperBound)
                    velocity = 0
                    hitBound = true
                }

                let currentUnit = Int((newValue / tickIncrement).rounded())
                if currentUnit != lastHapticUnit {
                    lastHapticUnit = currentUnit
                    Haptics.tick()
                }

                // Same short spring as the live drag, retriggered every frame
                // of the coast. SwiftUI redirects the in-flight animation
                // toward each new target rather than restarting it, which is
                // what keeps the numeric-text roll (and the ticks) reading as
                // one continuous deceleration instead of a stutter.
                withAnimation(.interactiveSpring(response: 0.15, dampingFraction: 0.86)) {
                    value = newValue
                }
                velocity *= decayFactor
                if hitBound { break }
            }

            guard !Task.isCancelled else { return }
            let snapped = (value / snapIncrement).rounded() * snapIncrement
            withAnimation(.interactiveSpring(response: 0.22, dampingFraction: 0.82)) {
                value = min(max(snapped, range.lowerBound), range.upperBound)
            }
        }
    }
}
