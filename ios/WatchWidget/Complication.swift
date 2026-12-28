import WidgetKit
import SwiftUI

struct YEntry: TimelineEntry {
    let date: Date
    let hole: Int, mid: Int, front: Int, back: Int
    let live: Bool
}

struct YProvider: TimelineProvider {
    func placeholder(in context: Context) -> YEntry { YEntry(date: Date(), hole: 7, mid: 152, front: 146, back: 160, live: true) }
    func getSnapshot(in context: Context, completion: @escaping (YEntry) -> Void) { completion(entry()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<YEntry>) -> Void) {
        completion(Timeline(entries: [entry()], policy: .after(Date().addingTimeInterval(300))))
    }
    private func entry() -> YEntry {
        let d = WatchShare.defaults
        let ts = d?.double(forKey: "ts") ?? 0
        let fresh = Date().timeIntervalSince1970 - ts < 600
        return YEntry(date: Date(), hole: d?.integer(forKey: "hole") ?? 0, mid: d?.integer(forKey: "mid") ?? 0,
                      front: d?.integer(forKey: "front") ?? 0, back: d?.integer(forKey: "back") ?? 0, live: fresh && (d?.integer(forKey: "mid") ?? 0) > 0)
    }
}

private let orange = Color(red: 1.0, green: 0.60, blue: 0.0)

struct YView: View {
    @Environment(\.widgetFamily) var family
    let e: YEntry
    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: -3) {
                    Text("H\(e.hole)").font(.system(size: 11, weight: .bold)).foregroundStyle(orange)
                    Text(e.live ? "\(e.mid)" : "--").font(.system(size: 19, weight: .heavy).monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.6).widgetAccentable()
                }
                .padding(.horizontal, 3)
            }
        case .accessoryRectangular:
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("HOLE \(e.hole)").font(.system(size: 12, weight: .bold)).foregroundStyle(orange)
                    Text(e.live ? "\(e.mid)" : "--").font(.system(size: 42, weight: .heavy).monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.6).padding(.vertical, -7).widgetAccentable()
                }
                Spacer(minLength: 0)
                if e.live {
                    VStack(alignment: .trailing, spacing: 2) {
                        edge("BACK", e.back)
                        edge("FRONT", e.front)
                    }
                } else {
                    Text("Start a round").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .accessoryCorner:
            Text(e.live ? "\(e.mid)" : "--").font(.system(size: 22, weight: .heavy).monospacedDigit())
                .widgetLabel("H\(e.hole) · F\(e.front > 0 ? String(e.front) : "—") B\(e.back > 0 ? String(e.back) : "—")")
        default:
            Text(e.live ? "H\(e.hole) \(e.mid) yds" : "GolfHub")
        }
    }

    private func edge(_ label: String, _ v: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(label).font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
            Text(v > 0 ? String(v) : "—").font(.system(size: 18, weight: .bold).monospacedDigit())
        }
        .lineLimit(1)
    }
}

@main
struct YardsComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "yards", provider: YProvider()) { e in
            YView(e: e).containerBackground(.black, for: .widget)
        }
        .configurationDisplayName("Yardage")
        .description("Distance to the pin")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryCorner, .accessoryInline])
    }
}
