// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import SwiftUI

/// The warm glow behind Replay's title and on its dark cards. Drawn by Luma.
enum ReplayColors {
    static let amber = Color(.sRGB, red: 0.95, green: 0.64, blue: 0.22)
    static let orange = Color(.sRGB, red: 0.93, green: 0.45, blue: 0.22)
    static let red = Color(.sRGB, red: 0.88, green: 0.26, blue: 0.25)
}

struct ReplayGlow: View {
    var body: some View {
        ZStack {
            RadialGradient(colors: [ReplayColors.red.opacity(0.9), .clear], center: .init(x: 0.72, y: 0.05),
                           startRadius: 0, endRadius: 260)
            RadialGradient(colors: [ReplayColors.amber.opacity(0.9), .clear], center: .init(x: 1.05, y: 0.45),
                           startRadius: 0, endRadius: 270)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A black card lit from its corners.
struct ReplayDarkCard: View {
    var body: some View {
        ZStack {
            Color(.sRGB, red: 0.03, green: 0.03, blue: 0.03)
            RadialGradient(colors: [ReplayColors.orange, .clear], center: .topLeading, startRadius: 0, endRadius: 230)
            RadialGradient(colors: [ReplayColors.amber.opacity(0.7), .clear], center: .bottomTrailing,
                           startRadius: 0, endRadius: 170)
        }
    }
}

/// The cover of the year's Replay playlist.
struct ReplayYearArtwork: View {
    let year: Int

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [ReplayColors.amber, ReplayColors.orange, ReplayColors.amber],
                               startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [ReplayColors.red.opacity(0.85), .clear], center: .init(x: 0, y: 0.6),
                               startRadius: 0, endRadius: width * 0.8)
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: "Replay")
                        .font(.system(size: width * 0.15, weight: .bold))
                    Text(verbatim: "’" + String(format: "%02d", year % 100))
                        .font(.system(size: width * 0.48, weight: .semibold))
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, width * 0.07)
                .padding(.top, geometry.size.height * 0.16)
            }
        }
        .accessibilityHidden(true)
    }
}

/// A milestone medal: a bright rim, a dial of ticks and the number reached.
struct ReplayMedal: View {
    let milestone: ReplayMilestone

    private var colors: [Color] {
        switch milestone.kind {
        case .minutes: [.green, .mint, .yellow, .green]
        case .plays: [.blue, .cyan, .indigo, .blue]
        case .artists: [.orange, .yellow, .pink, .orange]
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let tint = colors[0]
            ZStack {
                Circle()
                    .fill(AngularGradient(colors: colors, center: .center, angle: .degrees(-40)))
                Circle()
                    .fill(.black)
                    .padding(side * 0.08)
                Circle()
                    .fill(RadialGradient(colors: [tint.opacity(0.28), .black], center: .center,
                                         startRadius: 0, endRadius: side * 0.46))
                    .padding(side * 0.08)
                Circle()
                    .strokeBorder(.white.opacity(0.35), lineWidth: 1)
                    .padding(side * 0.08)
                ForEach(0..<48, id: \.self) { tick in
                    // The number sits where the side ticks would be.
                    if !(9...15).contains(tick), !(33...39).contains(tick) {
                        Capsule()
                            .fill(tint.opacity(tick % 4 == 0 ? 0.95 : 0.55))
                            .frame(width: side * 0.012, height: side * (tick % 4 == 0 ? 0.09 : 0.045))
                            .offset(y: -side * 0.3)
                            .rotationEffect(.degrees(Double(tick) * 7.5))
                    }
                }
                Text(ReplayFormat.number(milestone.threshold))
                    .font(.system(size: side * 0.17, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .frame(width: side * 0.7)
            }
            .frame(width: side, height: side)
            .shadow(color: tint.opacity(0.35), radius: side * 0.06)
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .accessibilityHidden(true)
    }

    static func title(_ kind: ReplayMilestone.Kind) -> String {
        switch kind {
        case .minutes: ReplayFormat.text("Minutes Listened")
        case .plays: ReplayFormat.text("Songs Played")
        case .artists: ReplayFormat.text("Artists Played")
        }
    }
}
