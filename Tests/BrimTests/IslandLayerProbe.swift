import AppKit
import QuartzCore

/// Reads the island window's layer tree as the window server is about to draw it: every layer that
/// can tint or blur what is behind the window (backdrops, materials, glass, filled layers), with its
/// in-flight frame in window points and its effective opacity. The film harness captures windows on
/// a path that draws system glass as a plain blur, so a material running ahead of the outline on the
/// real screen can hide from film; it cannot hide from the layer tree.
@MainActor
enum IslandLayerProbe {
  struct Record: Equatable {
    var kind: String
    var frame: CGRect
    var opacity: Float
    var masked: Bool
    var clipped: Bool
  }

  /// Layers under `root` that draw a material or a fill, visible (effective opacity > 0.01).
  static func materials(in root: CALayer) -> [Record] {
    var out: [Record] = []
    walk(root.presentation() ?? root, root: root.presentation() ?? root, opacity: 1, masked: false, clipped: false, into: &out)
    return out
  }

  private static func walk(_ layer: CALayer, root: CALayer, opacity: Float, masked: Bool, clipped: Bool,
                           into out: inout [Record]) {
    let model = layer.model()
    let effective = opacity * layer.opacity
    guard !layer.isHidden, effective > 0.01 else { return }
    let isMasked = masked || layer.mask != nil
    let isClipped = clipped || layer.masksToBounds
    let name = String(describing: type(of: model))
    let material = name.contains("Backdrop") || name.contains("Glass") || name.contains("Material")
      || name.contains("VisualEffect") || !(model.backgroundFilters ?? []).isEmpty
      || model.compositingFilter != nil
    let filled = (model.backgroundColor?.alpha ?? 0) > 0.01
    if material || filled, layer.bounds.width > 1, layer.bounds.height > 1 {
      let frame = layer.convert(layer.bounds, to: root)
      let tag = material ? "material:\(name)" : "fill:\(name)"
      out.append(Record(kind: tag, frame: frame, opacity: effective, masked: isMasked, clipped: isClipped))
    }
    for sublayer in layer.sublayers ?? [] {
      walk(sublayer, root: root, opacity: effective, masked: isMasked, clipped: isClipped, into: &out)
    }
  }

  static func line(_ t: Double, _ records: [Record]) -> String {
    let parts = records.map { r in
      String(format: "%@ x%.0f y%.0f w%.0f h%.0f a%.2f%@%@", r.kind, r.frame.minX, r.frame.minY, r.frame.width,
             r.frame.height, r.opacity, r.masked ? " M" : "", r.clipped ? " C" : "")
    }
    return String(format: "%.4f | ", t) + parts.joined(separator: " ; ")
  }
}
