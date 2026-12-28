import ChallengeLibrary
import SwiftUI

private struct CategorySymbol: View {
    let category: String
    var tile = false
    @Environment(\.appTheme) private var theme
    @ScaledMetric(relativeTo: .title2) private var side = 40

    var style: (name: String, color: Int) {
        switch category.lowercased() {
        case "forensics": ("viewfinder", 12)
        case "web": ("globe", 13)
        case "crypto": ("lock", 11)
        case "pwn": ("terminal", 9)
        case "reverse", "rev": ("cpu", 11)
        case "osint": ("magnifyingglass", 10)
        case "misc": ("cube", 14)
        default: ("tag", 12)
        }
    }

    var body: some View {
        let tint = Color(rgb: theme.palette.ansi[style.color])
        let size = tile ? side : side * 0.4
        Image(systemName: style.name)
            .font(tile ? .title2 : .body)
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tile ? tint.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 10))
            .accessibilityHidden(true)
    }
}

struct CategoryHeading: View {
    @Environment(\.appTheme) private var theme
    let category: String

    var body: some View {
        HStack(spacing: 7) {
            let symbol = CategorySymbol(category: category)
            symbol
            Text(category.uppercased()).font(.caption.bold()).tracking(1.1)
                .foregroundStyle(Color(rgb: theme.palette.ansi[symbol.style.color]))
        }
    }
}

struct RecentChallengeCard: View {
    let challenge: LibraryChallenge
    let ctf: String
    let date: Date?
    let compact: Bool
    @Environment(\.appTheme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                CategorySymbol(category: challenge.metadata.category, tile: true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(challenge.metadata.name).font(.title3.weight(.semibold))
                    Text(ctf).font(.callout).foregroundStyle(Color(rgb: theme.palette.secondary))
                }
                Spacer(minLength: 0)
                if compact {
                    VStack(alignment: .trailing, spacing: 3) { metadata }
                }
            }
            if !compact { HStack { metadata } }
        }
        .lineLimit(1)
        .padding(compact ? 11 : 15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: shape)
        .overlay(shape.strokeBorder(Color(rgb: theme.palette.edge)))
        .contentShape(shape)
    }

    @ViewBuilder private var metadata: some View {
        Text(challenge.metadata.category.capitalized).font(.callout)
            .foregroundStyle(Color(rgb: theme.palette.secondary))
        if !compact { Spacer(minLength: 4) }
        LastOpened(date: date)
    }
}

struct ChallengeLine: View {
    let challenge: LibraryChallenge
    let date: Date?
    @Environment(\.appTheme) private var theme
    @ScaledMetric(relativeTo: .callout) private var statusWidth = 106
    @ScaledMetric(relativeTo: .callout) private var timeWidth = 92

    var body: some View {
        HStack(spacing: 16) {
            name.frame(maxWidth: .infinity, alignment: .leading)
            let status = challenge.metadata.status
            Label(status.title, systemImage: status.symbolName)
                .font(.callout)
                .foregroundStyle(Color(rgb: theme.palette.secondary))
                .frame(width: statusWidth, alignment: .leading)
            LastOpened(date: date)
                .frame(width: timeWidth, alignment: .trailing)
        }
    }

    private var name: some View {
        HStack {
            Text(challenge.metadata.name).lineLimit(2).help(challenge.metadata.name)
            if let points = challenge.metadata.points {
                Text("\(points) pts")
                    .font(.caption.weight(.medium)).monospacedDigit()
                    .foregroundStyle(Color(rgb: theme.palette.secondary))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 5))
                    .fixedSize()
            }
            if challenge.metadata.flag != nil {
                Image(systemName: "flag").foregroundStyle(theme.accent).help("Flag recorded")
            }
        }
    }

}

private struct LastOpened: View {
    let date: Date?
    @Environment(\.appTheme) private var theme

    var body: some View {
        Group {
            if let date {
                TimelineView(.periodic(from: .now, by: 60)) { tick in
                    if tick.date.timeIntervalSince(date) < 60 {
                        Text("Just now")
                    } else {
                        Text(
                            date, format: .relative(presentation: .named, unitsStyle: .abbreviated))
                    }
                }
                .help(date.formatted(date: .long, time: .shortened))
            } else {
                Text("—").accessibilityLabel("Last opened time unavailable")
            }
        }
        .font(.callout)
        .foregroundStyle(Color(rgb: theme.palette.secondary))
    }
}
