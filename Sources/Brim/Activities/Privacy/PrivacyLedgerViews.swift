import SwiftUI

/// The open privacy indicator, like Control Center's "in use" list: who is using the microphone or
/// camera right now, then a quiet "Earlier today" with how long each app used it.
struct PrivacyActivityCard: View {
  @ObservedObject var ledger: PrivacyLedgerModel
  @ObservedObject var signals: SystemSignalsMonitor
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  static let earlierLimit = 3
  static let rowHeight: CGFloat = 46
  static let rowSpacing: CGFloat = 6
  static let earlierRowHeight: CGFloat = 18
  static let earlierHeaderHeight: CGFloat = 14

  /// The card's exact height, so the open island fits it (see `utilityContentHeight`).
  static func contentHeight(rows: Int, earlier: Int) -> CGFloat {
    let rows = CGFloat(max(1, rows))
    let now = rows * rowHeight + (rows - 1) * rowSpacing
    let shown = CGFloat(min(earlier, earlierLimit))
    guard shown > 0 else { return now }
    return now + IslandSpace.l + earlierHeaderHeight + shown * (rowSpacing + earlierRowHeight)
  }

  @MainActor
  static func contentHeight(ledger: PrivacyLedgerModel, signals: SystemSignalsMonitor) -> CGFloat {
    contentHeight(rows: PrivacyNowRow.rows(ledger: ledger, signals: signals).count, earlier: ledger.earlier().count)
  }

  var body: some View {
    let rows = PrivacyNowRow.rows(ledger: ledger, signals: signals)
    VStack(alignment: .leading, spacing: IslandSpace.l) {
      VStack(spacing: Self.rowSpacing) {
        ForEach(rows) { PrivacyNowRowView(row: $0) }
      }
      TimelineView(.periodic(from: .now, by: 10)) { context in
        let earlier = ledger.earlier(now: context.date)
        if !earlier.isEmpty { earlierSection(earlier) }
      }
    }
    .frame(maxWidth: .infinity, alignment: .topLeading)
    .animation(NotchMotion.layout(reduceMotion: reduceMotion), value: rows)
  }

  private func earlierSection(_ usage: [PrivacyUsage]) -> some View {
    VStack(alignment: .leading, spacing: Self.rowSpacing) {
      HStack {
        Text("Earlier today").font(IslandFont.caption).foregroundStyle(IslandInk.tertiary)
        Spacer(minLength: 0)
        if usage.count > Self.earlierLimit {
          Text(L10n.tr("+%lld more", usage.count - Self.earlierLimit))
            .font(IslandFont.caption).foregroundStyle(IslandInk.tertiary)
        }
      }
      .frame(height: Self.earlierHeaderHeight)
      ForEach(usage.prefix(Self.earlierLimit)) { item in
        HStack(spacing: IslandSpace.s) {
          PrivacyClientIcon(client: item.client, size: 16)
          Text(item.client.name).font(IslandFont.label).foregroundStyle(IslandInk.secondary).lineLimit(1)
          Spacer(minLength: IslandSpace.s)
          Image(systemName: item.client.device == .camera ? "video.fill" : "mic.fill")
            .font(.system(size: 9, weight: .semibold)).foregroundStyle(IslandInk.tertiary)
          Text(ShortDuration.text(seconds: item.seconds))
            .font(IslandFont.label).monospacedDigit().foregroundStyle(IslandInk.secondary)
        }
        .frame(height: Self.earlierRowHeight)
        .accessibilityElement(children: .combine)
      }
    }
  }
}

/// One "in use now" line: an app (or the sensor, when macOS does not name one) and since when.
struct PrivacyNowRow: Identifiable, Equatable {
  let client: PrivacyClient
  let since: Date?
  /// macOS reports the sensor in use but no app Brim can name (a system service, or the camera).
  let anonymous: Bool

  var id: String { "\(client.device.rawValue):\(client.bundleID ?? "")" }

  @MainActor
  static func rows(ledger: PrivacyLedgerModel, signals: SystemSignalsMonitor) -> [PrivacyNowRow] {
    var rows: [PrivacyNowRow] = []
    if signals.microphoneInUse {
      let apps = ledger.liveMicrophone.prefix(2)
      if apps.isEmpty {
        rows.append(PrivacyNowRow(
          client: PrivacyClient(device: .microphone, bundleID: nil, name: "Microphone"),
          since: ledger.microphoneSince, anonymous: true))
      } else {
        rows += apps.map { PrivacyNowRow(client: $0.client, since: $0.start, anonymous: false) }
      }
    }
    if signals.cameraInUse {
      rows.append(PrivacyNowRow(client: .camera, since: ledger.liveCamera?.start, anonymous: true))
    }
    return rows
  }

  /// "Microphone · since 14:02" under an app; "In use · since 14:02" under the bare sensor.
  var detail: String {
    let what = anonymous ? L10n.tr("In use") : L10n.tr(client.device == .camera ? "Camera" : "Microphone")
    guard let since else { return what }
    return what + " · " + L10n.tr("since %@", since.formatted(date: .omitted, time: .shortened))
  }
}

private struct PrivacyNowRowView: View {
  let row: PrivacyNowRow

  var body: some View {
    HStack(spacing: IslandSpace.m) {
      PrivacyClientIcon(client: row.client, size: 30)
      VStack(alignment: .leading, spacing: 1) {
        Text(row.client.name).font(IslandFont.headline).foregroundStyle(IslandInk.primary).lineLimit(1)
        Text(row.detail).font(IslandFont.caption).foregroundStyle(IslandInk.secondary).lineLimit(1)
      }
      Spacer(minLength: IslandSpace.s)
      // The same coloured dot macOS puts in the menu bar.
      Circle().fill(PrivacyTint.color(row.client.device)).frame(width: 7, height: 7)
    }
    .padding(.horizontal, IslandSpace.m)
    .frame(height: PrivacyActivityCard.rowHeight)
    .background(IslandFill.subtle, in: RoundedRectangle(cornerRadius: IslandRadius.medium, style: .continuous))
    .accessibilityElement(children: .combine)
  }
}

/// The app's icon, or the sensor's glyph on a tinted disc when there is no app to show.
struct PrivacyClientIcon: View {
  let client: PrivacyClient
  let size: CGFloat

  var body: some View {
    Group {
      if let bundleID = client.bundleID {
        AppIcon(bundleID: bundleID)
      } else {
        Image(systemName: client.device == .camera ? "video.fill" : "mic.fill")
          .font(.system(size: size * 0.45, weight: .semibold))
          .foregroundStyle(PrivacyTint.color(client.device))
          .frame(width: size, height: size)
          .background(PrivacyTint.color(client.device).opacity(0.18), in: Circle())
      }
    }
    .frame(width: size, height: size)
  }
}

/// The closed island's trailing slot for the indicator: the app's icon when exactly one app is using
/// the microphone, otherwise the usual "On".
struct PrivacyCompactTrailing: View {
  @ObservedObject var ledger: PrivacyLedgerModel

  var body: some View {
    let apps = ledger.liveMicrophone
    if apps.count == 1, let bundleID = apps.first?.bundleID {
      AppIcon(bundleID: bundleID).frame(width: 18, height: 18)
        .frame(width: NotchGeometry.compactTrailingWidth(for: .privacy))
        .transition(.blurReplace)
        .accessibilityLabel(apps.first?.name ?? "")
    } else {
      Text("On").font(CompactLayout.labelFont).foregroundStyle(IslandInk.primary).lineLimit(1)
        .frame(maxWidth: NotchGeometry.compactTrailingWidth(for: .privacy))
    }
  }
}

enum PrivacyTint {
  static func color(_ device: PrivacyDevice) -> Color { device == .camera ? .green : .orange }
}
