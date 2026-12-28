import WidgetKit
import SwiftUI
import ActivityKit
import AppIntents

private let orange = Color(red: 1.0, green: 0.60, blue: 0.0)

@main
struct LiveBundle: WidgetBundle {
    var body: some Widget { YardsLiveActivity() }
}

private let labelGray = Color(white: 0.68)

private func numFont(_ size: CGFloat) -> Font { Font.system(size: size, weight: .heavy).monospacedDigit() }

/// Small grey caption used next to every number.
private struct Caption: View {
    let text: String
    var size: CGFloat = 13
    var body: some View {
        Text(text).font(.system(size: size, weight: .bold)).foregroundStyle(labelGray).lineLimit(1).minimumScaleFactor(0.75)
    }
}

/// Lock-screen banner. Height budget is 160 pt; this adds up to about 141. Re-add it before growing anything:
/// 12 padding + 18 caption + 2 gap + 47 number + 10 gap + 40 buttons + 12 padding.
private struct LockScreenView: View {
    @Environment(\.isLuminanceReduced) var dim   // always-on lock screen
    let s: YardsAttributes.ContentState

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Caption(text: "HOLE \(s.hole) · PAR \(s.par)", size: 15)
                    number(s.mid, 60, Color.white)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Caption(text: "PLAYS", size: 15)
                    number(s.plays, 36, orange)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 4) {
                    edge("BACK", s.back)
                    edge("FRONT", s.front)
                }
            }
            HStack(spacing: 8) {
                Button(intent: AddShotIntent()) {
                    buttonLabel(s.shots > 0 ? "+ Shot (\(s.shots))" : "+ Shot", text: Color.black, fill: orange)
                }
                Button(intent: NextHoleIntent()) {
                    buttonLabel("Next hole", text: Color.white, fill: Color(white: 0.20))
                }
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    /// The negative padding trims the blank space a font leaves above and below digits.
    private func number(_ v: Int, _ size: CGFloat, _ color: Color) -> some View {
        Text("\(v)").font(numFont(size)).foregroundStyle(color)
            .lineLimit(1).minimumScaleFactor(0.6)
            .padding(.vertical, -size * 0.20)
    }

    private func edge(_ label: String, _ v: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Caption(text: label)
            Text("\(v)").font(numFont(20)).foregroundStyle(Color.white).lineLimit(1)
        }
    }

    private func buttonLabel(_ title: String, text: Color, fill: Color) -> some View {
        Text(title).font(.system(size: 16, weight: .heavy)).lineLimit(1)
            .foregroundStyle(dim ? labelGray : text)
            .frame(maxWidth: .infinity, minHeight: 40, maxHeight: 40)
            .background(RoundedRectangle(cornerRadius: 12).fill(dim ? Color(white: 0.12) : fill))
    }
}

struct YardsLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: YardsAttributes.self) { ctx in
            LockScreenView(s: ctx.state)
                .activityBackgroundTint(.black)
        } dynamicIsland: { ctx in
            let s = ctx.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 0) {
                        Caption(text: "HOLE")
                        Text("\(s.hole)").font(numFont(26)).foregroundStyle(Color.white)
                    }
                    .padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text("\(s.mid)").font(numFont(48)).foregroundStyle(Color.white)
                        .lineLimit(1).minimumScaleFactor(0.6).padding(.vertical, -7)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 0) {
                        Caption(text: "PLAYS")
                        Text("\(s.plays)").font(numFont(26)).foregroundStyle(orange)
                    }
                    .padding(.trailing, 6)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Caption(text: "FRONT")
                        Text("\(s.front)").font(numFont(18)).foregroundStyle(Color.white)
                        Spacer(minLength: 0)
                        Caption(text: "BACK")
                        Text("\(s.back)").font(numFont(18)).foregroundStyle(Color.white)
                    }
                    .padding(.horizontal, 6)
                }
            } compactLeading: {
                Text("H\(s.hole)").font(.system(size: 15, weight: .bold)).foregroundStyle(orange)
            } compactTrailing: {
                Text("\(s.mid)").font(.system(size: 16, weight: .heavy).monospacedDigit()).foregroundStyle(Color.white)
            } minimal: {
                Text("\(s.mid)").font(.system(size: 13, weight: .heavy).monospacedDigit()).foregroundStyle(orange)
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
        }
    }
}
