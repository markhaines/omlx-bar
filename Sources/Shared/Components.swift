import SwiftUI

// Ring, pill, tile and backdrop follow Bambu Bar's look (rolottr/bambu-bar, MIT): dark tiles,
// rounded numerals, a gradient ring, a glowing state dot.

struct ProgressRing: View {
    var progress: Double
    var tint: Color
    var lineWidth: CGFloat = 8

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.10), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: CGFloat(min(1, max(0, progress))))
                .stroke(AngularGradient(colors: [tint.opacity(0.55), tint], center: .center,
                                        startAngle: .degrees(0), endAngle: .degrees(360 * max(0.01, progress))),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: tint.opacity(0.35), radius: lineWidth * 0.5)
                .animation(.easeOut(duration: 0.6), value: progress)
        }
    }
}

struct StatePill: View {
    var state: ServerState

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(state.color).frame(width: 6, height: 6)
                .shadow(color: state.color.opacity(0.8), radius: 3)
            Text(state.title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(state.color)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Capsule().fill(state.color.opacity(0.14)))
    }
}

struct StatTile: View {
    var title: String
    var symbol: String
    var value: String
    var sub: String?
    var tint: Color
    var active = true

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(active ? tint : .secondary)
                Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            }
            Text(value)
                .font(.system(size: 19, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let sub {
                Text(sub).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.primary.opacity(0.07)))
    }
}

struct Backdrop: View {
    var body: some View {
        LinearGradient(colors: [Color(red: 0.16, green: 0.17, blue: 0.18), Color(red: 0.08, green: 0.09, blue: 0.10)],
                       startPoint: .top, endPoint: .bottom)
    }
}

/// The dial: the ring shows the state's progress (prompt read, load) or memory in use; the centre leads
/// with the number that matters now.
struct Dial: View {
    var s: Snapshot
    var size: CGFloat

    var body: some View {
        let state = s.state
        ZStack {
            ProgressRing(progress: state == .offline ? 0 : s.dialProgress,
                         tint: state == .ready || state == .idle || state == .generating ? Palette.memory : state.color,
                         lineWidth: size * 0.11)
            VStack(spacing: -1) {
                switch state {
                case .offline:
                    Image(systemName: "bolt.horizontal.circle").font(.system(size: size * 0.32, weight: .semibold))
                        .foregroundStyle(Palette.failed)
                case .generating:
                    Text("\(Int(s.tokensPerSecond.rounded()))").font(.system(size: size * 0.3, weight: .bold, design: .rounded))
                        .monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
                    Text("tok/s").font(.system(size: size * 0.14, weight: .bold, design: .rounded)).foregroundStyle(.secondary)
                case .prefilling, .loading:
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text("\(Int((s.dialProgress * 100).rounded(.down)))")
                            .font(.system(size: size * 0.3, weight: .bold, design: .rounded)).monospacedDigit()
                        Text("%").font(.system(size: size * 0.15, weight: .bold, design: .rounded)).foregroundStyle(.secondary)
                    }
                case .ready, .idle:
                    Image(systemName: "memorychip").font(.system(size: size * 0.24, weight: .semibold))
                        .foregroundStyle(state == .ready ? Palette.memory : .secondary)
                    Text("\(Int((s.memoryFraction * 100).rounded()))%")
                        .font(.system(size: size * 0.15, weight: .bold, design: .rounded)).foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .padding(size * 0.14)
        }
        .frame(width: size, height: size)
    }
}
