
#if DEBUG && targetEnvironment(simulator)
struct SimPreview: View {
    static let states: [(String, YardsAttributes.ContentState)] = [
        ("usual", .init(hole: 6, par: 5, mid: 151, plays: 146, front: 139, back: 164, shots: 3)),
        ("widest", .init(hole: 18, par: 5, mid: 583, plays: 598, front: 568, back: 600, shots: 12))]
    @MainActor static func measure() {
        for w in [343.0, 361.0, 371.0, 408.0] { for (n, s) in states { for size in [DynamicTypeSize.large, .accessibility5] {
            let v = LockScreenView(s: s).environment(\.dynamicTypeSize, size).environment(\.colorScheme, .dark)
            let h = UIHostingController(rootView: v).sizeThatFits(in: CGSize(width: w, height: 1000))
            let r = ImageRenderer(content: v.frame(width: w).background(Color.black)); r.scale = 3
            let img = r.uiImage
            SimPhone.say("LIVE width \(Int(w)) \(n) \(size) fits \(h.height) rendered \(img?.size.height ?? -1) \(h.height < 160 ? "OK" : "TOO TALL")")
            if size == .large, let d = img?.pngData() {
                try? d.write(to: URL.documentsDirectory.appending(path: "live-\(Int(w))-\(n).png"))
            }
        } } }
        fflush(stdout)
    }
    var body: some View {
        VStack(spacing: 14) {
            ForEach([343.0, 371.0], id: \.self) { w in
                ForEach(0..<2, id: \.self) { i in
                    LockScreenView(s: Self.states[i].1).frame(width: w).background(Color.black).clipShape(RoundedRectangle(cornerRadius: 24))
                }
            }
            LockScreenView(s: Self.states[0].1).environment(\.isLuminanceReduced, true).frame(width: 371).background(Color.black)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(white: 0.35))
        .onAppear { Self.measure() }
    }
}
#endif
