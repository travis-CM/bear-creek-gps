import SwiftUI

@main
struct BearCreekWatchApp: App {
    @StateObject private var model = WatchModel()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            WatchRoot().environmentObject(model)
                .onChange(of: phase) { _, p in model.setActive(p == .active) }
        }
    }
}

// Palette: white = real yards, orange = plays-like, grey = labels.
let distNum = Color.white
let playsNum = Color(red: 1.0, green: 0.60, blue: 0.0)
let labelGray = Color(white: 0.68)
let surface = Color(white: 0.15)
let sandColor = Color(red: 0.91, green: 0.83, blue: 0.60)
let waterColor = Color(red: 0.35, green: 0.66, blue: 0.94)
func yds(_ v: Double?) -> String { v.map { String(Int($0.rounded())) } ?? "--" }

/// Even-width digits, so numbers don't shift sideways as they tick.
func numFont(_ size: CGFloat) -> Font { Font.system(size: size, weight: .heavy).monospacedDigit() }

/// Small grey caption used above every number.
struct Caption: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 15, weight: .bold)).foregroundStyle(labelGray).lineLimit(1)
    }
}

/// One number. The negative padding trims the blank space a font leaves above and below digits.
struct Yards: View {
    let value: Double?
    let size: CGFloat
    let color: Color
    var body: some View {
        Text(yds(value))
            .font(numFont(size))
            .foregroundStyle(color)
            .lineLimit(1).minimumScaleFactor(0.6)
            .padding(.vertical, -size * 0.20)
    }
}

/// Flat button that dims while pressed.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1.0)
    }
}

/// Swipe left for hazards. Snaps back to the big number after 10 s or a swing.
struct WatchRoot: View {
    @EnvironmentObject var m: WatchModel
    var body: some View {
        TabView(selection: $m.page) {
            WatchView().tag(0)
            HazardView().tag(1)
        }
        .tabViewStyle(.page)
        .onAppear { m.start() }
    }
}

/// First screen: pin / center number, plays-like and the shot button. Scroll down for front & back of the green.
struct WatchView: View {
    @EnvironmentObject var m: WatchModel
    @Environment(\.isLuminanceReduced) var dim   // wrist down, always-on display

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        firstScreen(hero: heroSize(geo.size))
                            .padding(.bottom, min(geo.safeAreaInsets.bottom, 20) + 2)   // clear of the page dots
                            .frame(minHeight: geo.size.height + geo.safeAreaInsets.bottom)
                            .id("top")
                        Caption(text: "GREEN").padding(.top, 4).padding(.bottom, 6)
                        Group {
                            edgeRow("FRONT", m.front, wide: geo.size.width > 185)
                            edgeRow("BACK", m.back, wide: geo.size.width > 185)
                        }
                        .onAppear { m.detailShown() }
                        roundButton
                    }
                    .padding(.horizontal, 4)
                }
                .onChange(of: m.resetTick) { _, _ in
                    proxy.scrollTo("top", anchor: .top)
                }
            }
        }
    }

    /// Three digits fill the width of the watch, whatever its size.
    private func heroSize(_ s: CGSize) -> CGFloat {
        max(60, min(s.width * 0.48, s.height * 0.46))
    }

    private func firstScreen(hero: CGFloat) -> some View {
        VStack(spacing: 0) {
            holeBar
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                if m.pinSet {
                    Image(systemName: "flag.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(playsNum)
                }
                Caption(text: m.pinSet ? "PIN" : "CENTER")
            }
            .padding(.bottom, 2)
            Yards(value: m.dist, size: hero, color: distNum)
            Spacer(minLength: 0)
            if m.shotCount >= 0 {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 0) {
                        Caption(text: "PLAYS")
                        Yards(value: m.plays, size: hero * 0.52, color: playsNum)
                    }
                    Spacer(minLength: 0)
                    shotButton.frame(width: hero * 0.88)
                }
                .padding(.horizontal, 7)   // clear of the screen's rounded corners
            } else {
                HStack(spacing: 8) {
                    Caption(text: "PLAYS")
                    Yards(value: m.plays, size: hero * 0.60, color: playsNum)
                }
            }
        }
    }

    private var holeBar: some View {
        ZStack {   // arrows at the edges, label over the space between, so it fits the 40 mm watch
            HStack(spacing: 0) {
                stepButton("chevron.left", -1, "Previous hole", .leading)
                Spacer(minLength: 0)
                stepButton("chevron.right", 1, "Next hole", .trailing)
            }
            Text(m.holeLabel).font(.system(size: 17, weight: .bold)).foregroundStyle(Color.white)
                .lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 24).allowsHitTesting(false)
        }
    }

    private func stepButton(_ icon: String, _ d: Int, _ name: String, _ side: Alignment) -> some View {
        Button { m.step(d) } label: {
            Image(systemName: icon).font(.system(size: 17, weight: .bold)).foregroundStyle(labelGray)
                .padding(.horizontal, 7)
                .frame(width: 44, height: 30, alignment: side).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .opacity(dim ? 0.0 : 1.0)
        .accessibilityLabel(Text(name))
    }

    /// Solid orange when the watch is up; outline only on the always-on display.
    private var shotButton: some View {
        Button { m.logShot() } label: {
            VStack(spacing: 0) {
                Text(m.shotFlash ? "✓ Shot" : "+ Shot").font(.system(size: 17, weight: .heavy))
                if m.hole == m.curHole {
                    Text("\(m.shotCount) logged").font(.system(size: 13, weight: .bold))
                }
            }
            .lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 4)
            .foregroundStyle(dim ? labelGray : Color.black)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(RoundedRectangle(cornerRadius: 14).fill(dim ? Color.black : playsNum))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(dim ? Color(white: 0.32) : Color.clear, lineWidth: 1.5))
        }
        .buttonStyle(PressStyle())
    }

    private var roundButton: some View {
        Button { m.toggleWorkout() } label: {
            Text(m.workoutOn ? "● Live · End round" : "Start round")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(m.workoutOn ? Color.green : playsNum)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(RoundedRectangle(cornerRadius: 14).fill(dim ? Color.black : surface))
        }
        .buttonStyle(PressStyle())
        .padding(.top, 10)
    }

    private func edgeRow(_ label: String, _ v: (Double, Double)?, wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Caption(text: label)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Yards(value: v?.0, size: wide ? 54 : 50, color: distNum)
                Spacer(minLength: 0)
                Yards(value: v?.1, size: 34, color: playsNum)
            }
        }
        .padding(.vertical, 6)
    }
}

/// Swipe left: bunkers and water within 300 yards. Reach and carry, each with its plays-like.
struct HazardView: View {
    @EnvironmentObject var m: WatchModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(m.holeLabel).font(.system(size: 17, weight: .bold)).foregroundStyle(Color.white)
                if m.hazards.isEmpty {
                    Text("No hazards within 300 yds").font(.system(size: 18, weight: .semibold)).foregroundStyle(labelGray)
                }
                ForEach(m.hazards) { h in
                    hazardRow(h)
                }
                Text("Orange = plays like").font(.system(size: 13, weight: .semibold)).foregroundStyle(labelGray)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
        }
    }

    private func hazardRow(_ h: Hazard) -> some View {
        let tone: Color = h.name.hasPrefix("Water") ? waterColor : sandColor
        return VStack(alignment: .leading, spacing: 4) {
            Text(h.name).font(.system(size: 17, weight: .heavy)).foregroundStyle(tone)
            hazardLine("REACH", h.reach, h.reachPl)
            hazardLine("CARRY", h.carry, h.carryPl)
        }
        .padding(.leading, 10)
        .overlay(RoundedRectangle(cornerRadius: 1.5).fill(tone).frame(width: 3), alignment: .leading)
    }

    private func hazardLine(_ label: String, _ real: Double, _ plays: Double) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(label).font(.system(size: 13, weight: .bold)).foregroundStyle(labelGray).lineLimit(1).fixedSize()
            Spacer(minLength: 0)
            Yards(value: real, size: 28, color: distNum)
            Yards(value: plays, size: 20, color: playsNum)
        }
    }
}
