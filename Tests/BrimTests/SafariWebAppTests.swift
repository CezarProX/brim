import XCTest
@testable import Brim

final class SafariWebAppTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func makeApp(_ name: String, id: String, start: String) throws {
        let contents = folder.appendingPathComponent("\(name).app/Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": id, "Manifest": ["start_url": start]]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
    }

    func testFindsTheYouTubeMusicWebAppByItsSite() throws {
        try makeApp("Other", id: "com.apple.Safari.WebApp.A", start: "https://example.com/")
        try makeApp("Lookalike", id: "com.example.app", start: "https://music.youtube.com/")
        try makeApp("YouTube Music", id: "com.apple.Safari.WebApp.B", start: "https://music.youtube.com/?source=pwa")
        XCTAssertEqual(SafariWebApp.find(host: "music.youtube.com", in: folder), "com.apple.Safari.WebApp.B")
    }

    func testNothingFoundWithoutAWebApp() {
        XCTAssertNil(SafariWebApp.find(host: "music.youtube.com", in: folder))
    }

    func testWebAppSoundIsTappedThroughWebKit() {
        XCTAssertTrue(LiveAudioTargets.matches(process: "com.apple.WebKit.GPU", player: "com.apple.Safari.WebApp.B"))
    }
}
