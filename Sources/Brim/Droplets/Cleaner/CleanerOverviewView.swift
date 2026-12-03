import SwiftUI
import UniformTypeIdentifiers

/// The Cleaner's first screen: how full the disk is, a dotted bar coloured by category, the three
/// category totals, and the two ways in: drop an app (or press the trash button) to uninstall, or
/// the sparkle button to review caches. Nothing here moves a file; both lead to the review lists.
@MainActor
struct CleanerOverviewView: View {
  @ObservedObject var model: CleanerModel
  /// Back to the Widgets grid; the island skips its own header row for this widget.
  var onBack: (() -> Void)?
  @State private var dropTargeted = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  static let mint = Color(red: 0.36, green: 0.89, blue: 0.75)
  static let appsTint = Color(red: 0.2, green: 0.56, blue: 1)
  static let cachesTint = Color(red: 1, green: 0.6, blue: 0.2)

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header
      CleanerStorageBarView(storage: model.storage).frame(height: 46).padding(.top, 16)
      Spacer(minLength: 8)
      categories
      Spacer(minLength: 8)
      footer
    }
    .padding(.top, 4)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .contentShape(Rectangle())
    .onDrop(of: [UTType.fileURL], isTargeted: $dropTargeted, perform: accept)
    .overlay {
      RoundedRectangle(cornerRadius: 18, style: .continuous)
        .strokeBorder(Self.mint.opacity(dropTargeted ? 0.85 : 0), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
        .padding(-6)
        .allowsHitTesting(false)
    }
    .animation(NotchMotion.feedback(reduceMotion: reduceMotion), value: dropTargeted)
  }

  // MARK: Header

  private var header: some View {
    HStack(alignment: .top, spacing: 10) {
      VStack(alignment: .leading, spacing: 5) {
        Text(model.storage.map { CleanerStorage.format($0.used) } ?? "–")
          .font(.system(size: 27, weight: .bold)).monospacedDigit().foregroundStyle(IslandInk.primary)
          .contentTransition(.numericText())
        Text(model.storage.map { L10n.tr("%@ available", CleanerStorage.format($0.available)) } ?? " ")
          .font(.system(size: 13, weight: .medium)).foregroundStyle(Color.white.opacity(0.7))
      }
      .lineLimit(1)
      Spacer(minLength: 8)
      HStack(spacing: 10) {
        if let storage = model.storage {
          Text(L10n.tr("of %@", CleanerStorage.format(storage.total)))
            .font(.system(size: 14, weight: .semibold)).monospacedDigit().foregroundStyle(Color.white.opacity(0.7))
        }
        if let onBack {
          CleanerRoundButton(symbol: "chevron.left", size: 34, help: L10n.tr("Back to Widgets"), action: onBack)
            .keyboardShortcut(.cancelAction)
        }
        CleanerRoundButton(symbol: "arrow.clockwise", size: 34, help: L10n.tr("Measure again")) {
          model.measureStorage(force: true)
        }
        .disabled(model.isMeasuring)
        .opacity(model.isMeasuring ? 0.5 : 1)
      }
      .frame(height: 34)
    }
  }

  // MARK: Categories

  private var categories: some View {
    HStack(spacing: 30) {
      category("square.grid.2x2.fill", tint: Self.appsTint, bytes: model.storage?.apps, help: L10n.tr("Apps"))
      category("square.stack.3d.up.fill", tint: Self.cachesTint, bytes: model.storage?.caches, help: L10n.tr("Caches you can clear"))
      category("gearshape.fill", tint: Color.white.opacity(0.55), bytes: model.storage?.system, help: L10n.tr("System and other files"))
    }
    .padding(.horizontal, 8)
    .frame(height: 26)
  }

  private func category(_ symbol: String, tint: Color, bytes: Int64?, help: String) -> some View {
    HStack(spacing: 6) {
      Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(tint)
        .frame(width: 20)
      Spacer(minLength: 0)
      if let bytes {
        Text(CleanerStorage.format(bytes)).font(.system(size: 14, weight: .semibold)).monospacedDigit()
          .foregroundStyle(Color.white.opacity(0.78)).lineLimit(1)
          .transition(.opacity)
      } else {
        ProgressView().controlSize(.small).environment(\.colorScheme, .dark)
      }
    }
    .frame(maxWidth: .infinity)
    .help(help)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(help)
    .accessibilityValue(bytes.map { CleanerStorage.format($0) } ?? L10n.tr("Measuring…"))
    .animation(NotchMotion.feedback(reduceMotion: reduceMotion), value: bytes)
  }

  // MARK: Footer

  private var footer: some View {
    HStack(spacing: 10) {
      footerNote
      Spacer(minLength: 8)
      CleanerRoundButton(
        symbol: "sparkles", size: 42, foreground: Self.mint, background: Self.mint.opacity(0.24),
        help: L10n.tr("Review caches to clean")
      ) { model.openList(.caches) }
      CleanerRoundButton(symbol: "trash", size: 42, help: L10n.tr("Choose an app to uninstall")) {
        model.openList(.uninstall)
      }
    }
    .frame(height: 44)
  }

  @ViewBuilder private var footerNote: some View {
    if let refusal = model.dropRefusal, !dropTargeted {
      Label(refusal.message, systemImage: "exclamationmark.circle.fill")
        .font(.system(size: 13, weight: .medium)).foregroundStyle(Color.orange)
        .labelStyle(.titleAndIcon).lineLimit(2)
    } else if let message = model.message, !dropTargeted {
      Label(message, systemImage: "checkmark.circle.fill")
        .font(.system(size: 13, weight: .medium)).foregroundStyle(Color.white.opacity(0.75))
        .labelStyle(.titleAndIcon).lineLimit(2)
    } else {
      Text(dropTargeted ? L10n.tr("Release to review what it leaves behind") : L10n.tr("Drop an app to uninstall"))
        .font(.system(size: 14, weight: .medium))
        .foregroundStyle(dropTargeted ? Self.mint : Color.white.opacity(0.75)).lineLimit(1)
    }
  }

  private func accept(_ providers: [NSItemProvider]) -> Bool {
    guard let provider = providers.first else { return false }
    _ = provider.loadDataRepresentation(for: .fileURL) { data, _ in
      guard let data, let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
      Task { @MainActor in model.drop(url) }
    }
    return true
  }
}

/// The dotted storage bar: six rows of small rounded squares, coloured per column kind.
struct CleanerStorageBarView: View {
  let storage: CleanerStorage?
  private let pitch: CGFloat = 6.4
  private let dot: CGFloat = 3.9
  private let inset: CGFloat = 7

  var body: some View {
    Canvas { context, size in
      let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
      context.fill(shape.path(in: CGRect(origin: .zero, size: size)), with: .color(.white.opacity(0.055)))
      let count = max(1, Int((size.width - 2 * inset + pitch - dot) / pitch))
      let cells = storage.map { CleanerStorageBar.columns($0, count: count) } ?? Array(repeating: .free, count: count)
      let rows = CleanerStorageBar.rows
      let rowPitch = (size.height - 2 * inset - dot) / CGFloat(max(1, rows - 1))
      let usedEnd = cells.lastIndex { $0 != .free }.map { inset + CGFloat($0) * pitch + dot + (pitch - dot) / 2 }
      if let usedEnd {
        // The used part sits on a lighter band, as if lit from behind.
        let band = CGRect(x: 0, y: 0, width: min(size.width, usedEnd + 1), height: size.height)
        context.fill(
          UnevenRoundedRectangle(cornerRadii: .init(topLeading: 11, bottomLeading: 11), style: .continuous).path(in: band),
          with: .color(.white.opacity(0.06)))
      }
      for (column, kind) in cells.enumerated() {
        let x = inset + CGFloat(column) * pitch
        if let glow = Self.glow(kind) {
          let rect = CGRect(x: x - (pitch - dot) / 2, y: 3, width: pitch, height: size.height - 6)
          context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(glow))
        }
        for row in 0..<rows {
          let rect = CGRect(x: x, y: inset + CGFloat(row) * rowPitch, width: dot, height: dot)
          let shade = CleanerStorageBar.brightness(column: column, row: row)
          context.fill(Path(roundedRect: rect, cornerRadius: 0.9), with: .color(Self.color(kind, shade: shade)))
        }
      }
    }
    .accessibilityElement()
    .accessibilityLabel(Text("Storage"))
    .accessibilityValue(storage.map { L10n.tr("%@ used of %@", CleanerStorage.format($0.used), CleanerStorage.format($0.total)) } ?? "")
  }

  static func color(_ kind: StorageCell, shade: Double) -> Color {
    switch kind {
    case .apps: CleanerOverviewView.appsTint.opacity(0.45 + 0.55 * shade)
    case .caches: CleanerOverviewView.cachesTint.opacity(0.45 + 0.55 * shade)
    case .system: Color.white.opacity(0.08 + 0.8 * shade * shade)
    case .free: Color.white.opacity(0.1 + 0.08 * shade)
    }
  }

  static func glow(_ kind: StorageCell) -> Color? {
    switch kind {
    case .apps: CleanerOverviewView.appsTint.opacity(0.22)
    case .caches: CleanerOverviewView.cachesTint.opacity(0.22)
    case .system, .free: nil
    }
  }
}

/// A round glyph button: the refresh, clean and uninstall buttons of the overview.
struct CleanerRoundButton: View {
  let symbol: String
  var size: CGFloat = 34
  var foreground: Color = Color.white.opacity(0.85)
  var background: Color = Color.white.opacity(0.14)
  let help: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: symbol).font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(foreground)
        .frame(width: size, height: size).background(background, in: Circle()).contentShape(Circle())
    }
    .buttonStyle(IslandPressStyle(pressedScale: 0.92)).help(help).accessibilityLabel(help)
  }
}
