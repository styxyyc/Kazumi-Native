import SwiftUI

#if os(macOS)
typealias LaunchIcon = MacAppIcon
#else
typealias LaunchIcon = HomeIcon
#endif

/// Use the same rounded paper silhouette as Kazumi.icon/Assets/Foot.svg.
/// The Finder and Dock tiles retain their backgrounds and lighting.
private struct FoldSilhouette: Shape {
    static let hinge = UnitPoint(x: 282.0 / 1024, y: 0.5)

    func path(in rect: CGRect) -> Path {
        let r = rect.width / 1024
        let upper = CGPoint(x: rect.minX + Self.hinge.x * rect.width, y: rect.midY - 340 * r)
        let lower = CGPoint(x: upper.x, y: rect.midY + 340 * r)
        let tip = CGPoint(x: upper.x + 340 * sqrt(3.0) * r, y: rect.midY)
        var p = Path()
        p.move(to: CGPoint(x: upper.x, y: rect.midY))
        p.addArc(tangent1End: upper, tangent2End: tip, radius: 65 * r)
        p.addArc(tangent1End: tip, tangent2End: lower, radius: 65 * r)
        p.addArc(tangent1End: lower, tangent2End: upper, radius: 65 * r)
        p.closeSubpath()
        return p
    }
}

/// The spine and both creases meet behind the paper at the same angles
/// as the original icon. A broad penumbra surrounds a narrower core.
private struct FoldLight: View {
    let icon: LaunchIcon
    let dark: Bool
    static let paddingFactor = 1.4
    static let anchor = UnitPoint(x: 0.5 + (FoldSilhouette.hinge.x - 0.5) / paddingFactor, y: 0.5)

    private var tint: Color {
        switch (icon, dark) {
        case (.amber, true): Color(red: 1, green: 0.66, blue: 0.29)
        case (.ocean, true): Color(red: 0.26, green: 0.67, blue: 1)
        case (.teal, true): Color(red: 0.28, green: 0.94, blue: 0.9)
        case (.indigo, true): Color(red: 0.52, green: 0.55, blue: 1)
        case (.amber, false): Color(red: 0.45, green: 0.30, blue: 0.19)
        case (.ocean, false): Color(red: 0.12, green: 0.28, blue: 0.50)
        case (.teal, false): Color(red: 0.04, green: 0.31, blue: 0.35)
        case (.indigo, false): Color(red: 0.17, green: 0.20, blue: 0.46)
        }
    }

    var body: some View {
        let ink = tint
        Canvas { context, size in
            let unit = size.width / Self.paddingFactor
            let root = CGPoint(x: size.width * Self.anchor.x, y: size.height * Self.anchor.y)
            let length = unit
            func strokes(color: Color, width: CGFloat, blur: CGFloat) {
                var layer = context
                layer.addFilter(.blur(radius: blur * unit))
                layer.drawLayer { rays in
                    for direction: CGFloat in [-1, 1] {
                        for spine in [true, false] {
                            let tip = CGPoint(x: root.x + (spine ? 0 : 0.69) * length,
                                              y: root.y + direction * (spine ? 0.435 : 0.398) * length)
                            var line = Path()
                            line.move(to: root)
                            line.addLine(to: tip)
                            let gradient = Gradient(stops: [
                                // Keep the junction quiet. The diagonals start under
                                // the fold and never pile up four bright caps there.
                                .init(color: color.opacity(spine ? 0.46 : 0), location: 0),
                                .init(color: color.opacity(spine ? 0.72 : 0), location: 0.17),
                                .init(color: color, location: 0.40),
                                .init(color: color, location: 0.64),
                                .init(color: color.opacity(0.76), location: 0.80),
                                .init(color: color.opacity(0), location: 1),
                            ])
                            rays.stroke(line, with: .linearGradient(gradient, startPoint: root, endPoint: tip),
                                        style: .init(lineWidth: width * unit, lineCap: .butt))
                        }
                    }
                }
            }
            if dark {
                strokes(color: ink.opacity(0.67), width: 0.104, blur: 0.055)
                strokes(color: ink.opacity(0.94), width: 0.062, blur: 0.021)
                strokes(color: .white.opacity(0.68), width: 0.021, blur: 0.012)
            } else {
                // Diffuse reflected colour only, like the icon's paper shadow.
                strokes(color: ink.opacity(0.32), width: 0.113, blur: 0.054)
                strokes(color: ink.opacity(0.58), width: 0.069, blur: 0.026)
            }
        }
        .allowsHitTesting(false)
    }
}

struct KazumiLaunchMark: View, Animatable {
    static let duration = 1.45
    let icon: LaunchIcon
    var progress: Double
    var bundle: Bundle = .main
    @Environment(\.colorScheme) private var scheme

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    struct Frame {
        let scale: Double
        let iconOpacity: Double
        let backgroundOpacity: Double
        let reach: Double
        let lightOpacity: Double

        init(_ progress: Double) {
            func ease(_ start: Double, _ end: Double) -> Double {
                let x = min(max(0, (progress - start) / (end - start)), 1)
                return x * x * x * (x * (x * 6 - 15) + 10)
            }
            // Each phase meets the next at zero velocity and acceleration.
            scale = 0.86 + 0.14 * ease(0, 0.49) + 0.08 * ease(0.49, 1)
            iconOpacity = ease(0, 0.23) * (1 - ease(0.53, 0.95))
            // One 170 ms burst at the folded edge's midpoint. The four tips
            // travel together, then the halo lingers while the library fades in.
            reach = 0.08 + 0.91 * ease(0.22, 0.338) + 0.05 * ease(0.338, 0.80)
            lightOpacity = ease(0.232, 0.32) * (1 - 0.18 * ease(0.36, 0.53)) * (1 - ease(0.53, 0.88))
            backgroundOpacity = 1 - ease(0.43, 1)
        }
    }

    private var artwork: Image {
        #if os(macOS)
        icon.artwork(dark: scheme == .dark, bundle: bundle)
        #else
        Image(scheme == .dark ? icon.night : icon.daylight, bundle: bundle)
        #endif
    }

    private var backdrop: Color {
        #if os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #else
        Color(uiColor: .systemBackground)
        #endif
    }

    var body: some View {
        let frame = Frame(progress)
        GeometryReader { proxy in
            let shortest = min(proxy.size.width, proxy.size.height)
            #if os(macOS)
            let side = min(186, max(138, shortest * 0.23))
            #else
            let side = min(164, max(96, shortest * 0.29))
            #endif
            let lightSide = side * FoldLight.paddingFactor
            ZStack {
                backdrop.opacity(frame.backgroundOpacity)
                ZStack {
                    FoldLight(icon: icon, dark: scheme == .dark)
                        .frame(width: lightSide, height: lightSide)
                        .scaleEffect(frame.reach, anchor: FoldLight.anchor)
                        .opacity(frame.lightOpacity)
                    artwork
                        .resizable().interpolation(.high).frame(width: side, height: side)
                        .clipShape(FoldSilhouette())
                        .compositingGroup()
                        .shadow(color: .black.opacity(0.12), radius: 5, y: 3)
                        .opacity(frame.iconOpacity)
                }
                .scaleEffect(frame.scale, anchor: FoldLight.anchor)
            }
        }
    }
}
