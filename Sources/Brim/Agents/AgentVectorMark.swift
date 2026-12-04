import SwiftUI

/// Brim's own drawing of each product's mark, used when nothing better is installed: Claude's pixel mascot,
/// the Codex cloud with its prompt, Cursor's cube, Antigravity's arch and OpenCode's block.
struct AgentVectorMark: View {
  let tool: CodingAgentSession.Tool
  var size: CGFloat = 20

  var body: some View {
    Canvas { context, canvas in
      let rect = CGRect(origin: .zero, size: canvas)
      switch tool {
      case .claude: Self.clawd(&context, rect)
      case .codex: Self.codex(&context, rect)
      case .cursor: Self.cube(&context, rect)
      case .openCode: Self.block(&context, rect)
      case .antigravity: Self.arch(&context, rect)
      }
    }
    .frame(width: size, height: size)
  }

  static let clawdColor = Color(red: 0.851, green: 0.467, blue: 0.341)

  /// The mascot on an 11 × 4 grid: body, arms out, two eyes cut into the middle row, four legs.
  private static func clawd(_ context: inout GraphicsContext, _ rect: CGRect) {
    let width = rect.width, height = width * 38 / 47
    let origin = CGPoint(x: rect.minX, y: rect.midY - height / 2)
    let cell = CGSize(width: width / 11, height: height / 4)
    func cells(_ columns: [Int], row: Int, top: CGFloat = 0) -> [CGRect] {
      columns.map {
        CGRect(x: origin.x + CGFloat($0) * cell.width, y: origin.y + (CGFloat(row) + top) * cell.height,
               width: cell.width + 0.01, height: cell.height * (1 - top) + 0.01)
      }
    }
    var shape = Path()
    for box in cells(Array(1...9), row: 0) + cells([0, 1, 3, 4, 5, 6, 7, 9, 10], row: 1) + cells([2, 8], row: 1, top: 0.5)
      + cells(Array(1...9), row: 2) + cells([1, 3, 7, 9], row: 3)
    {
      shape.addRect(box)
    }
    context.fill(shape, with: .color(clawdColor))
  }

  /// A scalloped cloud in Codex's blue-violet with a white `>_` prompt.
  private static func codex(_ context: inout GraphicsContext, _ rect: CGRect) {
    let center = CGPoint(x: rect.midX, y: rect.midY)
    let unit = rect.width
    var cloud = Path(ellipseIn: CGRect(x: center.x - unit * 0.32, y: center.y - unit * 0.32, width: unit * 0.64, height: unit * 0.64))
    for index in 0..<8 {
      let angle = Double(index) * .pi / 4 + .pi / 8
      let bump = CGPoint(x: center.x + cos(angle) * unit * 0.27, y: center.y + sin(angle) * unit * 0.27)
      cloud.addEllipse(in: CGRect(x: bump.x - unit * 0.18, y: bump.y - unit * 0.18, width: unit * 0.36, height: unit * 0.36))
    }
    let gradient = Gradient(colors: [Color(red: 0.72, green: 0.66, blue: 1.0), Color(red: 0.36, green: 0.42, blue: 0.98),
                                     Color(red: 0.20, green: 0.30, blue: 0.95)])
    context.fill(cloud, with: .linearGradient(gradient, startPoint: CGPoint(x: rect.minX, y: rect.minY),
                                              endPoint: CGPoint(x: rect.maxX, y: rect.maxY)))
    let ink = StrokeStyle(lineWidth: unit * 0.085, lineCap: .round, lineJoin: .round)
    var chevron = Path()
    chevron.move(to: CGPoint(x: unit * 0.31, y: unit * 0.38))
    chevron.addLine(to: CGPoint(x: unit * 0.43, y: unit * 0.49))
    chevron.addLine(to: CGPoint(x: unit * 0.31, y: unit * 0.60))
    context.stroke(chevron, with: .color(.white), style: ink)
    var underscore = Path()
    underscore.move(to: CGPoint(x: unit * 0.52, y: unit * 0.61))
    underscore.addLine(to: CGPoint(x: unit * 0.68, y: unit * 0.61))
    context.stroke(underscore, with: .color(.white), style: ink)
  }

  /// An isometric cube in three greys with the light top face.
  private static func cube(_ context: inout GraphicsContext, _ rect: CGRect) {
    let w = rect.width, h = rect.height
    let top = CGPoint(x: w * 0.5, y: h * 0.08), center = CGPoint(x: w * 0.5, y: h * 0.5)
    let upperLeft = CGPoint(x: w * 0.12, y: h * 0.29), upperRight = CGPoint(x: w * 0.88, y: h * 0.29)
    let lowerLeft = CGPoint(x: w * 0.12, y: h * 0.71), lowerRight = CGPoint(x: w * 0.88, y: h * 0.71)
    let bottom = CGPoint(x: w * 0.5, y: h * 0.92)
    func face(_ points: [CGPoint], _ white: Double) {
      var path = Path()
      path.addLines(points)
      path.closeSubpath()
      context.fill(path, with: .color(Color(white: white)))
    }
    face([top, upperRight, center, upperLeft], 0.92)
    face([upperLeft, center, bottom, lowerLeft], 0.55)
    face([center, upperRight, lowerRight, bottom], 0.34)
    // The bright facet that turns the cube into Cursor's pointer.
    face([center, upperRight, CGPoint(x: w * 0.5, y: h * 0.71)], 0.78)
    var outline = Path()
    outline.addLines([top, upperRight, lowerRight, bottom, lowerLeft, upperLeft])
    outline.closeSubpath()
    context.stroke(outline, with: .color(edge), style: StrokeStyle(lineWidth: max(0.75, w * 0.03), lineJoin: .round))
  }

  /// Keeps the light greys of Cursor and OpenCode visible on the light Settings window too.
  private static let edge = Color(white: 0.5, opacity: 0.7)

  /// A rounded block with a hollow top and a filled lower half.
  private static func block(_ context: inout GraphicsContext, _ rect: CGRect) {
    let w = rect.width, h = rect.height
    let outer = CGRect(x: w * 0.18, y: h * 0.10, width: w * 0.64, height: h * 0.80)
    context.fill(Path(roundedRect: outer, cornerRadius: w * 0.05), with: .color(Color(white: 0.92)))
    context.stroke(Path(roundedRect: outer, cornerRadius: w * 0.05), with: .color(edge), lineWidth: max(0.75, w * 0.03))
    let inner = CGRect(x: w * 0.32, y: h * 0.26, width: w * 0.36, height: h * 0.48)
    context.fill(Path(roundedRect: inner, cornerRadius: w * 0.02), with: .color(Color(white: 0.12)))
    let lower = CGRect(x: w * 0.32, y: h * 0.50, width: w * 0.36, height: h * 0.24)
    context.fill(Path(lower), with: .color(Color(white: 0.55)))
  }

  /// The arch, warm at its peak and blue at its feet.
  private static func arch(_ context: inout GraphicsContext, _ rect: CGRect) {
    let w = rect.width, h = rect.height
    var arch = Path()
    arch.move(to: CGPoint(x: w * 0.12, y: h * 0.84))
    arch.addCurve(to: CGPoint(x: w * 0.5, y: h * 0.16), control1: CGPoint(x: w * 0.30, y: h * 0.70),
                  control2: CGPoint(x: w * 0.34, y: h * 0.16))
    arch.addCurve(to: CGPoint(x: w * 0.88, y: h * 0.84), control1: CGPoint(x: w * 0.66, y: h * 0.16),
                  control2: CGPoint(x: w * 0.70, y: h * 0.70))
    let gradient = Gradient(stops: [
      .init(color: Color(red: 0.93, green: 0.40, blue: 0.30), location: 0),
      .init(color: Color(red: 0.90, green: 0.72, blue: 0.30), location: 0.18),
      .init(color: Color(red: 0.45, green: 0.72, blue: 0.45), location: 0.32),
      .init(color: Color(red: 0.32, green: 0.53, blue: 0.93), location: 0.6),
    ])
    context.stroke(arch, with: .linearGradient(gradient, startPoint: CGPoint(x: w * 0.6, y: h * 0.14), endPoint: CGPoint(x: w * 0.5, y: h * 0.86)),
                   style: StrokeStyle(lineWidth: w * 0.15, lineCap: .round, lineJoin: .round))
  }
}
