import AppKit

/// Pictures of the app's own windows, so a demo run can be checked without Screen Recording access.
@MainActor
enum DemoSnapshot {
  private typealias WindowImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

  static func save(to folder: URL) {
    // The call is marked unavailable in the SDK but still present; an app may always picture its own windows.
    guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return }
    let capture = unsafeBitCast(symbol, to: WindowImage.self)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let includingWindow: UInt32 = 1 << 3
    let bestResolution: UInt32 = 1 << 3
    for (index, window) in NSApp.windows.enumerated() where window.isVisible && window.windowNumber > 0 && window.frame.width > 1 {
      guard let image = capture(.null, includingWindow, UInt32(truncatingIfNeeded: window.windowNumber), bestResolution)?.takeRetainedValue(),
        let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
      else { continue }
      let name = "\(index)-\(type(of: window))-\(window.frame.width.rounded())x\(window.frame.height.rounded()).png"
      try? png.write(to: folder.appendingPathComponent(name))
    }
  }
}
