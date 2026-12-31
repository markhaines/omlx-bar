import SwiftUI
import WidgetKit

// Desktop widget layouts, after Bambu Bar's small and medium widgets. Shared so the app's --render can draw them.
// A widget only refreshes when macOS allows it, so live figures carry their age ("2 min ago").

/// Small: dial top left, power beside it, model and state underneath.
struct SmallWidgetView: View {
    var s: Snapshot
    var date: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                Dial(s: s, size: 58).widgetAccentable()
                VStack(alignment: .leading, spacing: 1) {
                    Text(s.state.title.uppercased())
                        .font(.system(size: 9.5, weight: .bold)).tracking(0.4)
                        .foregroundStyle(s.state.color).lineLimit(1)
                        .widgetAccentable()
                    PowerFigure(watts: s.powerWatts, size: 19)
                    Text("at the wall").font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Spacer(minLength: 4)
            if let u = s.usage {
                // Bambu Bar's filament line slot: today's running totals.
                HStack(spacing: 5) {
                    Image(systemName: "text.bubble").font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Palette.blue).widgetAccentable()
                    Text("Today \(Format.count(u.total_tokens)) · \(u.requests) req")
                        .font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
                }
                Spacer(minLength: 4)
            }
            HStack(spacing: 6) {
                Text(s.modelName)
                    .font(.system(size: 12.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 0)
                if s.model != nil, s.state != .loading, let token = s.feedToken { UnloadButton(token: token) }
            }
            AgeLine(s: s, date: date)
        }
    }
}

/// Medium: dial and model on the left half's lead, then tiles for power, memory and today.
struct MediumWidgetView: View {
    var s: Snapshot
    var date: Date

    var body: some View {
        HStack(spacing: 14) {
            Dial(s: s, size: 96).widgetAccentable()
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("oMLX").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Circle().fill(s.state.color).frame(width: 6, height: 6).widgetAccentable()
                    Text(s.state.title).font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(s.state.color).lineLimit(1).widgetAccentable()
                }
                HStack(spacing: 6) {
                    Text(s.modelName)
                        .font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    if s.model != nil, s.state != .loading, let token = s.feedToken { UnloadButton(token: token) }
                }
                .padding(.top, 3)
                AgeLine(s: s, date: date)
                Spacer(minLength: 6)
                HStack(spacing: 6) {
                    MiniTile(symbol: "bolt.fill", value: Format.watts(s.powerWatts), tint: Palette.amber)
                    MiniTile(symbol: "memorychip",
                             value: s.memoryText.components(separatedBy: " / ").first ?? "–", tint: Palette.memory)
                    MiniTile(symbol: "text.bubble",
                             value: s.usage.map { Format.count($0.total_tokens) } ?? "–", tint: Palette.blue)
                }
            }
        }
    }
}

/// "44 W" with a smaller unit, like Bambu Bar's percentage.
struct PowerFigure: View {
    var watts: Double?
    var size: CGFloat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(watts.map { "\(Int($0.rounded()))" } ?? "–")
                .font(.system(size: size, weight: .semibold, design: .rounded)).monospacedDigit()
            Text("W").font(.system(size: size * 0.55, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
    }
}

/// Who is using the model, else the detail line, with how old the figures are once they are more than a minute old.
struct AgeLine: View {
    var s: Snapshot
    var date: Date

    var body: some View {
        HStack(spacing: 3) {
            Text(s.callerText ?? s.detail).lineLimit(1)
            if date.timeIntervalSince(s.updatedAt) > 60 {
                Text("·")
                Text(s.updatedAt, style: .relative).lineLimit(1)
            }
        }
        .font(.system(size: 10.5)).foregroundStyle(.secondary).monospacedDigit()
    }
}

struct MiniTile: View {
    var symbol: String
    var value: String
    var tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Image(systemName: symbol).font(.system(size: 9, weight: .semibold)).foregroundStyle(tint).widgetAccentable()
            Text(value).font(.system(size: 14, weight: .semibold, design: .rounded)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.07)))
    }
}
