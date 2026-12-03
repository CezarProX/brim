import SwiftUI

/// Sizes of the compact download activity. Both wings get `wingContent` points: the left holds the
/// arrow and the time left ("59 secs"), the right a thin bar and the percent ("100").
enum DownloadCompactMetrics {
    static let glyphGap: CGFloat = 6
    static let barWidth: CGFloat = 48
    static let barHeight: CGFloat = 4
    static let wingContent: CGFloat = 92
}

/// Left of the camera, first part: a plain down arrow while the file arrives, a check once it is in.
struct DownloadCompactLeading: View {
    let snapshot: DownloadSnapshot
    var body: some View {
        Image(systemName: snapshot.percent == 100 ? "checkmark.circle" : "arrow.down")
            .font(.system(size: CompactLayout.glyphSize, weight: .semibold))
            .foregroundStyle(IslandInk.primary)
            .contentTransition(.symbolEffect(.replace))
            .accessibilityHidden(true)
    }
}

/// Left of the camera, beside the arrow: the time left from the observed rate ("2 secs"); nothing
/// while there is no rate to go by.
struct DownloadCompactTimeLeft: View {
    let snapshot: DownloadSnapshot
    var body: some View {
        if let text = snapshot.leadingText {
            Text(text)
                .font(CompactLayout.labelFont).monospacedDigit().foregroundStyle(IslandInk.primary)
                .lineLimit(1).minimumScaleFactor(CompactLayout.labelMinimumScale)
                .contentTransition(.numericText(countsDown: true))
                .animation(.spring(duration: 0.3, bounce: 0), value: text)
        }
    }
}

/// The thin white progress line with a soft glow on its filled part.
struct DownloadThinBar: View {
    let fraction: Double
    var height: CGFloat = DownloadCompactMetrics.barHeight

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.2))
                Capsule().fill(Color.white)
                    .frame(width: max(height, proxy.size.width * min(1, max(0, fraction))))
                    .shadow(color: .white.opacity(0.55), radius: 3)
            }
        }
        .frame(height: height)
        .animation(.spring(duration: 0.45, bounce: 0), value: fraction)
    }
}

/// Right of the camera: the bar and the percent, or the size so far when the total is unknown.
struct DownloadCompactTrailing: View {
    let snapshot: DownloadSnapshot
    var body: some View {
        HStack(spacing: CompactLayout.barSpacing) {
            if let fraction = snapshot.fraction {
                DownloadThinBar(fraction: fraction).frame(width: DownloadCompactMetrics.barWidth)
            }
            Text(snapshot.trailingText)
                .font(CompactLayout.labelFont).monospacedDigit().foregroundStyle(IslandInk.primary)
                .lineLimit(1).minimumScaleFactor(CompactLayout.labelMinimumScale)
                .frame(minWidth: snapshot.percent == nil ? nil : CompactLayout.percentWidth, alignment: .trailing)
                .contentTransition(.numericText())
                .animation(.spring(duration: 0.3, bounce: 0), value: snapshot.trailingText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(snapshot.percent.map { L10n.tr("Download %lld percent", $0) } ?? snapshot.trailingText)
    }
}

/// Both wings in one row, for hosts that draw the wings themselves (tests, previews).
struct DownloadCompactView: View {
    @ObservedObject var model: DownloadProgressModel
    var notchWidth: CGFloat = 190
    var body: some View {
        if let snapshot = model.active { DownloadCompactRow(snapshot: snapshot, notchWidth: notchWidth) }
    }
}

/// The compact activity for one snapshot: arrow and time left, the camera gap, bar and percent.
struct DownloadCompactRow: View {
    let snapshot: DownloadSnapshot
    var notchWidth: CGFloat = 190
    var body: some View {
        CompactWingsRow(
            leftWing: CompactLayout.wing(content: DownloadCompactMetrics.wingContent),
            rightWing: CompactLayout.wing(content: DownloadCompactMetrics.wingContent),
            notchWidth: notchWidth
        ) {
            HStack(spacing: DownloadCompactMetrics.glyphGap) {
                DownloadCompactLeading(snapshot: snapshot)
                    .frame(width: NotchGeometry.compactGlyph, height: NotchGeometry.compactGlyph)
                DownloadCompactTimeLeft(snapshot: snapshot)
            }
        } trailing: {
            DownloadCompactTrailing(snapshot: snapshot)
        }
    }
}

/// The open island's view of a running download: the file name, the bar and what is left.
struct DownloadActivityCard: View {
    let snapshot: DownloadSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: IslandSpace.s) {
            HStack(spacing: IslandSpace.s) {
                Image(systemName: "arrow.down").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(IslandInk.primary)
                Text(snapshot.name).font(IslandFont.title).foregroundStyle(IslandInk.primary).lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                if let percent = snapshot.percent {
                    Text("\(percent)%").font(IslandFont.headline).monospacedDigit().foregroundStyle(IslandInk.primary)
                        .contentTransition(.numericText())
                }
            }
            if let fraction = snapshot.fraction { DownloadThinBar(fraction: fraction, height: 5) }
            Text(detail).font(IslandFont.caption).foregroundStyle(IslandInk.secondary).monospacedDigit()
                .contentTransition(.numericText(countsDown: true))
        }
        .padding(IslandSpace.l)
        .glassCard(radius: IslandRadius.medium)
    }

    private var detail: String {
        let size = ByteCountFormatter.string(fromByteCount: snapshot.bytes, countStyle: .file)
        let more = snapshot.count > 1 ? " · " + L10n.tr("%lld downloads", snapshot.count) : ""
        return [size, snapshot.timeLeftText.map { L10n.tr("%@ left", $0) }].compactMap { $0 }.joined(separator: " · ") + more
    }
}
