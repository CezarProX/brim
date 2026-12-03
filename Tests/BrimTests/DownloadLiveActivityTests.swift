import Foundation
import Testing

@testable import Brim

/// The compact download activity: time left from observed progress only, the percent beside the
/// thin bar, and the landing line (size · folder).
@Suite struct DownloadLiveActivityTests {
  private let t0 = Date(timeIntervalSince1970: 1_000)

  @Test func timeLeftNeedsTwoSamplesOfRealProgress() {
    var eta = DownloadETA()
    eta.add(bytes: 0, at: t0)
    #expect(eta.secondsLeft(bytes: 0, total: 1000, now: t0) == nil)
    eta.add(bytes: 250, at: t0 + 1)
    let left = try! #require(eta.secondsLeft(bytes: 250, total: 1000, now: t0 + 1))
    #expect(abs(left - 3) < 0.01)
  }

  @Test func aStalledDownloadShowsNoTimeLeft() {
    var eta = DownloadETA()
    eta.add(bytes: 0, at: t0)
    eta.add(bytes: 100, at: t0 + 1)
    eta.add(bytes: 100, at: t0 + 2)
    #expect(eta.secondsLeft(bytes: 100, total: 1000, now: t0 + 2) != nil)
    // No new bytes for longer than the stall limit: the rate is unknown, not a guess.
    let stalled = t0 + 1 + DownloadETA.stallAfter + 1
    eta.add(bytes: 100, at: stalled)
    #expect(eta.secondsLeft(bytes: 100, total: 1000, now: stalled) == nil)
    // Bytes flow again: an estimate comes back.
    eta.add(bytes: 400, at: stalled + 1)
    #expect(eta.secondsLeft(bytes: 400, total: 1000, now: stalled + 1) != nil)
  }

  @Test func noTotalMeansNoTimeLeftAndNoPercent() {
    var eta = DownloadETA()
    eta.add(bytes: 0, at: t0)
    eta.add(bytes: 500, at: t0 + 1)
    #expect(eta.secondsLeft(bytes: 500, total: nil, now: t0 + 1) == nil)
    let snapshot = DownloadSnapshot(name: "a.zip", bytes: 48_000_000, fraction: nil, secondsLeft: nil, count: 1)
    #expect(snapshot.percent == nil)
    #expect(snapshot.timeLeftText == nil)
    #expect(snapshot.trailingText == ByteCountFormatter.string(fromByteCount: 48_000_000, countStyle: .file))
  }

  @Test func percentRoundsDownSoOnlyAFinishedFileReads100() {
    func snap(_ fraction: Double) -> DownloadSnapshot {
      DownloadSnapshot(name: "a", bytes: 1, fraction: fraction, secondsLeft: nil, count: 1)
    }
    #expect(snap(0).percent == 0)
    #expect(snap(0.776).percent == 77)
    #expect(snap(0.999).percent == 99)
    #expect(snap(1).percent == 100)
    #expect(snap(0.776).trailingText == "77")
  }

  @Test func leadingShowsTimeLeftOrNothing() {
    let timed = DownloadSnapshot(name: "a", bytes: 1, fraction: 0.5, secondsLeft: 1.6, count: 1)
    #expect(timed.leadingText == "2 secs")
    // No rate yet (or a stall): the arrow stands alone rather than showing a guess.
    let unknown = DownloadSnapshot(name: "a", bytes: 1, fraction: 0.5, secondsLeft: nil, count: 1)
    #expect(unknown.leadingText == nil)
  }

  @Test func formatsSecondsWithPlural() {
    #expect(DownloadETA.format(0.2) == "1 sec")
    #expect(DownloadETA.format(1) == "1 sec")
    #expect(DownloadETA.format(1.4) == "2 secs")
    #expect(DownloadETA.format(59) == "59 secs")
    #expect(DownloadETA.format(61) == "2 min")
  }

  @Test func landingLineIsSizeAndFolder() {
    #expect(DownloadLanding.detail(bytes: 620_000, folderName: "Downloads")
      == ByteCountFormatter.string(fromByteCount: 620_000, countStyle: .file) + " · Downloads")
    #expect(DownloadLanding.detail(bytes: nil, folderName: "Downloads") == "Downloads")
  }

  @Test func wingsFitTheLongestReadouts() {
    let leading = NotchGeometry.compactGlyph + DownloadCompactMetrics.glyphGap
      + CompactLayout.labelWidth("59 secs", limit: 200)
    let trailing = DownloadCompactMetrics.barWidth + CompactLayout.barSpacing + CompactLayout.percentWidth
    #expect(DownloadCompactMetrics.wingContent >= leading)
    #expect(DownloadCompactMetrics.wingContent >= trailing)
    #expect(NotchGeometry.compactTrailingWidth(for: .download) == DownloadCompactMetrics.wingContent)
  }
}
