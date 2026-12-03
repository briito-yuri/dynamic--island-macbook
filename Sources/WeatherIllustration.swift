import SwiftUI

struct WeatherIllustration: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let sky: Sky
    var isDay = true

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: reduceMotion)) { timeline in
            let time = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            GeometryReader { proxy in
                let size = min(proxy.size.width, proxy.size.height)
                ZStack {
                    Circle().fill(glow.opacity(0.20)).frame(width: size * 0.78).blur(radius: 20)
                    if sky == .clear {
                        Image(systemName: isDay ? "sun.max.fill" : "moon.stars.fill")
                            .font(.system(size: size * 0.48, weight: .medium))
                            .foregroundStyle(isDay ? Color(red: 1, green: 0.78, blue: 0.41) : Color(red: 0.82, green: 0.89, blue: 1))
                            .rotationEffect(.degrees(isDay ? time.truncatingRemainder(dividingBy: 72) * 5 : 0))
                            .offset(x: size * 0.04, y: -size * 0.10)
                        cloud(size: size * 0.22, shade: 0.78)
                            .offset(x: -size * 0.27 + 7 * sin(time * 0.34), y: size * 0.16)
                    } else {
                        cloud(size: size * 0.34, shade: 0.36)
                            .offset(x: -size * 0.17 + 8 * sin(time * 0.30), y: -size * 0.18)
                        if sky == .rain || sky == .snow {
                            precipitation(time: time)
                                .frame(width: size * 0.46, height: size * 0.40)
                                .offset(y: size * 0.18)
                        }
                        cloud(size: size * 0.48, shade: 0.93)
                            .offset(x: 5 * sin(time * 0.27), y: -size * 0.10)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.accessibilityHidden(true)
    }

    private var glow: Color {
        switch sky {
        case .clear: .orange
        case .cloudy: .gray
        case .rain: .cyan
        case .snow: .blue
        }
    }

    private func cloud(size: CGFloat, shade: Double) -> some View {
        Image(systemName: "cloud.fill").font(.system(size: size)).foregroundStyle(.white.opacity(shade))
            .shadow(color: .black.opacity(0.14), radius: 7, y: 4)
    }

    private func precipitation(time: TimeInterval) -> some View {
        Canvas { context, size in
            for i in 0..<15 {
                let progress = (time * (sky == .rain ? 1.2 : 0.43) + Double(i) * 0.237).truncatingRemainder(dividingBy: 1)
                let x = size.width * (Double((i * 17) % 41) / 48 + 0.08)
                let y = size.height * progress
                let opacity = min(1, (1 - progress) * 3)
                if sky == .rain {
                    var line = Path()
                    line.move(to: CGPoint(x: x + 3, y: y - 7))
                    line.addLine(to: CGPoint(x: x, y: y))
                    context.stroke(line, with: .color(.cyan.opacity(0.73 * opacity)),
                                   style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                } else {
                    let width = i.isMultiple(of: 4) ? 3.8 : 2.3
                    let drift = sin(progress * 8 + Double(i)) * 5
                    context.fill(Path(ellipseIn: CGRect(x: x + drift, y: y, width: width, height: width)),
                                 with: .color(.white.opacity(0.89 * opacity)))
                }
            }
        }.clipped()
    }
}

extension Sky {
    var gradient: [Color] {
        switch self {
        case .clear: [Color(red: 0.19, green: 0.36, blue: 0.50), Color(red: 0.11, green: 0.18, blue: 0.31)]
        case .cloudy: [Color(red: 0.29, green: 0.34, blue: 0.46), Color(red: 0.16, green: 0.18, blue: 0.27)]
        case .rain: [Color(red: 0.13, green: 0.30, blue: 0.40), Color(red: 0.10, green: 0.17, blue: 0.29)]
        case .snow: [Color(red: 0.29, green: 0.41, blue: 0.54), Color(red: 0.15, green: 0.24, blue: 0.38)]
        }
    }
}
