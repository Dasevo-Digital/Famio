import CryptoKit
import EventKit
import PhotosUI
import QuickLook
import UIKit
import UniformTypeIdentifiers
import UserNotifications
import VisionKit
import XCTest

@testable import Runner

class LocationQueueTests: XCTestCase {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  private func fix(_ secondsAgo: TimeInterval) -> [String: Any] {
    ["lat": 52.5, "lon": 13.4, "acc": 20.0,
     "at": Int64((now.timeIntervalSince1970 - secondsAgo) * 1000)]
  }

  private func times(_ queue: LocationQueue) -> [Int64] {
    queue.fixes.compactMap(LocationQueue.time)
  }

  func testOnlyOneUploadRunsAndAFollowUpIsRequested() {
    var queue = LocationQueue()
    queue.add(fix(30), now: now)
    let first = queue.beginUpload()
    XCTAssertEqual(first?.count, 1)
    queue.add(fix(20), now: now)
    XCTAssertNil(queue.beginUpload())
    XCTAssertTrue(queue.finishUpload(confirmed: first))
    XCTAssertEqual(times(queue), [LocationQueue.time(fix(20))!])
    XCTAssertEqual(queue.beginUpload()?.count, 1)
    XCTAssertFalse(queue.finishUpload(confirmed: nil))
  }

  func testAnswersInSwappedOrderKeepLaterFixes() {
    var queue = LocationQueue()
    queue.add(fix(50), now: now)
    queue.add(fix(40), now: now)
    let older = queue.fixes
    queue.add(fix(30), now: now)
    let newer = queue.fixes
    queue.add(fix(20), now: now)
    queue.add(fix(10), now: now)
    // The newer upload answers first, the older one afterwards.
    queue.confirm(newer)
    queue.confirm(older)
    XCTAssertEqual(times(queue), [fix(20), fix(10)].compactMap(LocationQueue.time))
  }

  func testFailedUploadKeepsEverything() {
    var queue = LocationQueue()
    queue.add(fix(20), now: now)
    _ = queue.beginUpload()
    queue.add(fix(10), now: now)
    _ = queue.finishUpload(confirmed: nil)
    XCTAssertEqual(queue.fixes.count, 2)
  }

  func testKeepsAtMost24HoursAnd500Fixes() {
    var queue = LocationQueue()
    queue.add(fix(25 * 60 * 60), now: now)
    XCTAssertTrue(queue.fixes.isEmpty)
    for i in 0..<520 { queue.add(fix(Double(600 - i)), now: now) }
    XCTAssertEqual(queue.fixes.count, LocationQueue.maxCount)
    XCTAssertEqual(queue.fixes.first.flatMap(LocationQueue.time), LocationQueue.time(fix(580)))
  }

  func testMergeSkipsDuplicatesAndSorts() {
    var queue = LocationQueue()
    queue.add(fix(10), now: now)
    queue.merge([fix(30), fix(10)], now: now)
    XCTAssertEqual(times(queue), [fix(30), fix(10)].compactMap(LocationQueue.time))
  }

  func testSealedFileNeedsTheKey() throws {
    let key = SymmetricKey(size: .bits256)
    let data = try XCTUnwrap(LocationQueue.seal([fix(10)], key: key))
    XCTAssertNil(String(data: data, encoding: .utf8).flatMap { $0.contains("52.5") ? $0 : nil })
    let restored = try XCTUnwrap(LocationQueue.open(data, key: key))
    XCTAssertEqual(restored.compactMap(LocationQueue.time), [LocationQueue.time(fix(10))!])
    XCTAssertNil(LocationQueue.open(data, key: SymmetricKey(size: .bits256)))
  }
}

class ShareInboxTests: XCTestCase {
  private let manager = FileManager.default

  func testKeepsInProgressFoldersAndReadsPublishedSharesInOrder() throws {
    let temp = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? manager.removeItem(at: temp) }
    let inbox = temp.appendingPathComponent("Share")
    let unfinished = inbox.appendingPathComponent("00-legacy-in-progress")
    let staged = inbox.appendingPathComponent(".staging").appendingPathComponent("02")
    try manager.createDirectory(at: unfinished, withIntermediateDirectories: true)
    try manifest("second", at: staged)
    try manifest("first", at: inbox.appendingPathComponent("01"))

    XCTAssertEqual(ShareInbox.take(from: inbox, temporary: temp)?["text"] as? String, "first")
    XCTAssertNil(ShareInbox.take(from: inbox, temporary: temp))
    XCTAssertTrue(manager.fileExists(atPath: unfinished.path))
    XCTAssertTrue(manager.fileExists(atPath: staged.path))

    try manager.moveItem(at: staged, to: inbox.appendingPathComponent("02"))
    XCTAssertEqual(ShareInbox.take(from: inbox, temporary: temp)?["text"] as? String, "second")
    XCTAssertNil(ShareInbox.take(from: inbox, temporary: temp))
  }

  func testExpiresAbandonedFoldersAndKeepsFilesTogetherOnCopyFailure() throws {
    let temp = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? manager.removeItem(at: temp) }
    let inbox = temp.appendingPathComponent("Share")
    let abandoned = inbox.appendingPathComponent(".staging").appendingPathComponent("old")
    try manager.createDirectory(at: abandoned, withIntermediateDirectories: true)
    let old = Date(timeIntervalSinceNow: -25 * 60 * 60)
    try manager.setAttributes([.creationDate: old], ofItemAtPath: abandoned.path)
    let share = inbox.appendingPathComponent("01")
    try manifest("two files", at: share, files: ["one.txt", "two.txt"])
    try Data([1]).write(to: share.appendingPathComponent("one.txt"))

    XCTAssertNil(ShareInbox.take(from: inbox, temporary: temp))
    XCTAssertFalse(manager.fileExists(atPath: abandoned.path))
    XCTAssertTrue(manager.fileExists(atPath: share.appendingPathComponent("one.txt").path))
    try Data([2]).write(to: share.appendingPathComponent("two.txt"))

    let result = try XCTUnwrap(ShareInbox.take(from: inbox, temporary: temp))
    let files = try XCTUnwrap(result["files"] as? [[String: String]])
    XCTAssertEqual(files.map { $0["name"] }, ["one.txt", "two.txt"])
    let second = try XCTUnwrap(files.last?["path"])
    XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: second)), Data([2]))
    XCTAssertFalse(manager.fileExists(atPath: share.path))
  }

  func testKeepsTheInboxOutOfBackups() throws {
    let temp = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? manager.removeItem(at: temp) }
    let inbox = temp.appendingPathComponent("Share")
    try manifest("text", at: inbox.appendingPathComponent("01"))

    XCTAssertEqual(ShareInbox.take(from: inbox, temporary: temp)?["text"] as? String, "text")
    let values = try inbox.resourceValues(forKeys: [.isExcludedFromBackupKey])
    XCTAssertEqual(values.isExcludedFromBackup, true)
  }

  private func manifest(_ text: String, at folder: URL, files: [String] = []) throws {
    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    let payload: [String: Any] = ["text": text, "files": files.map { ["file": $0] }]
    let json = try JSONSerialization.data(withJSONObject: payload)
    try json.write(to: folder.appendingPathComponent("share.json"))
  }
}

class OpenedFilesTests: XCTestCase {
  private let manager = FileManager.default

  func testCalendarFilesAreMeasuredBeforeReading() throws {
    let temp = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try manager.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: temp) }
    let small = temp.appendingPathComponent("small.ics")
    try Data(repeating: 65, count: 64).write(to: small)
    let large = temp.appendingPathComponent("large.ics")
    try Data(repeating: 65, count: 65).write(to: large)

    XCTAssertEqual(OpenedFiles.calendarFile(at: small, limit: 64)?.count, 64)
    XCTAssertNil(OpenedFiles.calendarFile(at: large, limit: 64))
    XCTAssertNil(OpenedFiles.calendarFile(at: temp, limit: 64))
    XCTAssertNil(OpenedFiles.calendarFile(at: temp.appendingPathComponent("gone.ics")))
  }

  /// iOS's copies in Documents/Inbox are Famio's to delete, nothing else
  /// (#515).
  func testOnlyCopiesInTheInboxAreFamios() throws {
    let documents = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let inbox = documents.appendingPathComponent("Inbox")
    try manager.createDirectory(at: inbox, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: documents) }
    let copy = inbox.appendingPathComponent("Termine.ics")
    XCTAssertTrue(OpenedFiles.isInboxCopy(copy, documents: documents))
    XCTAssertFalse(
      OpenedFiles.isInboxCopy(documents.appendingPathComponent("Termine.ics"), documents: documents))
    XCTAssertFalse(
      OpenedFiles.isInboxCopy(
        inbox.appendingPathComponent("sub/Termine.ics"), documents: documents))
    XCTAssertFalse(OpenedFiles.isInboxCopy(URL(string: "famio://open")!, documents: documents))
  }
}

class FormerInstallTests: XCTestCase {
  /// The keychain outlives a deleted app; only a new installation forgets
  /// what is left there, an updated one keeps its session (#501).
  func testOnlyANewInstallationForgetsTheKeychain() {
    XCTAssertTrue(FormerInstall.isNewInstall(preferenceKeys: [], supportFiles: []))
    // System frameworks add their own keys; hidden files are no data.
    XCTAssertTrue(
      FormerInstall.isNewInstall(
        preferenceKeys: ["AKLastLocale", "NSLanguages"], supportFiles: [".DS_Store"]))
    XCTAssertFalse(
      FormerInstall.isNewInstall(preferenceKeys: ["flutter.serverUrl"], supportFiles: []))
    XCTAssertFalse(
      FormerInstall.isNewInstall(preferenceKeys: ["famio.location.enabled"], supportFiles: []))
    XCTAssertFalse(FormerInstall.isNewInstall(preferenceKeys: [], supportFiles: ["famio_m1.db"]))
  }
}

class NativeNoticeTests: XCTestCase {
  func testArrivalsOpenTheLocation() {
    let loud = NativeNotice.content(title: "Famio", body: "Mia ist zu Hause", loud: true)
    XCTAssertEqual(loud.sound, .default)
    XCTAssertEqual(NativeNotice.target(of: loud), "section:location")
    XCTAssertEqual(NativeNotice.presentation(of: loud), [.banner, .list, .sound])
  }

  func testInTheQuietTimeTheyMakeNoSound() {
    let quiet = NativeNotice.content(title: "Famio", body: "Mia ist zu Hause", loud: false)
    XCTAssertNil(quiet.sound)
    XCTAssertEqual(NativeNotice.target(of: quiet), "section:location")
    XCTAssertEqual(NativeNotice.presentation(of: quiet), [.list])
  }

  func testThoseOfThePluginAreLeftToIt() {
    let content = UNMutableNotificationContent()
    content.userInfo = ["NotificationId": 7, "payload": "task:t1"]
    XCTAssertNil(NativeNotice.target(of: content))
    XCTAssertNil(NativeNotice.presentation(of: content))
  }
}

class PrivacyCoverTests: XCTestCase {
  func testPickersStayWhenFamioComesBackLocked() {
    XCTAssertTrue(PrivacyCover.isPicker(UIImagePickerController()))
    // Simulators without a camera refuse to create the document camera.
    if VNDocumentCameraViewController.isSupported {
      XCTAssertTrue(PrivacyCover.isPicker(VNDocumentCameraViewController()))
    }
    XCTAssertTrue(PrivacyCover.isPicker(PHPickerViewController(configuration: .init())))
    XCTAssertTrue(
      PrivacyCover.isPicker(UIDocumentPickerViewController(forOpeningContentTypes: [.pdf])))
    // A document's preview and the share sheet show Famio's data: they close.
    XCTAssertFalse(PrivacyCover.isPicker(QLPreviewController()))
    XCTAssertFalse(
      PrivacyCover.isPicker(UIActivityViewController(activityItems: [], applicationActivities: nil)))
  }
}

class DeviceCalendarTests: XCTestCase {
  private let berlin = TimeZone(identifier: "Europe/Berlin")!

  /// With a real calendar on the device: `xcrun simctl privacy <id> grant
  /// calendar <bundle id>` before the run, skipped otherwise.
  func testReadsTheCalendarsChosen() throws {
    try XCTSkipUnless(DeviceCalendar.granted, "calendars not allowed")
    let store = DeviceCalendar.shared.store
    let source = try XCTUnwrap(store.sources.first { $0.sourceType == .local })
    func calendar(_ title: String) throws -> EKCalendar {
      let made = EKCalendar(for: .event, eventStore: store)
      made.title = title
      made.source = source
      try store.saveCalendar(made, commit: true)
      return made
    }
    let work = try calendar("Geheimprojekt")
    let other = try calendar("Verein")
    defer {
      try? store.removeCalendar(work, commit: true)
      try? store.removeCalendar(other, commit: true)
    }
    let day = Calendar.current.startOfDay(for: Date().addingTimeInterval(86_400))
    func add(
      _ title: String, _ from: Double, _ to: Double, in calendar: EKCalendar,
      _ change: (EKEvent) -> Void = { _ in }
    ) throws {
      let event = EKEvent(eventStore: store)
      event.title = title
      event.calendar = calendar
      event.startDate = day.addingTimeInterval(from * 3600)
      event.endDate = day.addingTimeInterval(to * 3600)
      event.availability = .busy
      change(event)
      try store.save(event, span: .thisEvent)
    }
    try add("Personalgespräch", 10, 12, in: work)
    try add("Mittag", 15, 16, in: work) { $0.availability = .free }
    try add("Messe", 48, 72, in: work) { $0.isAllDay = true }
    try add("Turnier", 8, 9, in: other)

    let until = day.addingTimeInterval(7 * 86_400)
    let ids = [work.calendarIdentifier]
    let times = DeviceCalendar.shared.times(of: ids, from: day, to: until, titles: false)
    // A simulator's own calendar may not keep "free": then it is busy.
    let free = work.supportedEventAvailabilities.contains(.free)
    XCTAssertEqual(times.count, free ? 2 : 3)
    for entry in times {
      XCTAssertTrue(Set(entry.keys).isSubset(of: ["start", "end", "first", "last"]))
    }
    let start = Int(day.addingTimeInterval(10 * 3600).timeIntervalSince1970 * 1000)
    XCTAssertTrue(times.contains { $0["start"] as? Int == start })
    XCTAssertEqual(times.filter { $0["first"] != nil }.count, 1)
    // Nothing chosen is nothing read, not everything.
    XCTAssertTrue(
      DeviceCalendar.shared.times(of: [], from: day, to: until, titles: false).isEmpty)
    XCTAssertTrue(
      DeviceCalendar.shared.times(of: ["weg"], from: day, to: until, titles: false).isEmpty)
    let named = DeviceCalendar.shared.times(of: ids, from: day, to: until, titles: true)
    XCTAssertTrue(named.contains { $0["title"] as? String == "Personalgespräch" })
  }

  private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

  /// Only when, never what (#691).
  func testAMeetingIsItsTimes() {
    let times = DeviceCalendar.times(
      start: at("2027-01-04T09:00:00Z"), end: at("2027-01-04T10:00:00Z"), allDay: false,
      zone: berlin)
    XCTAssertEqual(Set(times.keys), ["start", "end"])
    XCTAssertEqual(times["start"] as? Int, 1_799_053_200_000)
    XCTAssertEqual(times["end"] as? Int, 1_799_056_800_000)
  }

  /// All-day ones are days of the device's zone, however iOS ends them, also
  /// over the clock change on 28 March.
  func testAllDayOnesAreCalendarDays() {
    for (start, end, first, last) in [
      ("2027-01-03T23:00:00Z", "2027-01-04T22:59:59Z", "2027-01-04", "2027-01-04"),
      ("2027-01-03T23:00:00Z", "2027-01-04T23:00:00Z", "2027-01-04", "2027-01-04"),
      ("2027-01-03T23:00:00Z", "2027-01-03T23:00:00Z", "2027-01-04", "2027-01-04"),
      ("2027-03-26T23:00:00Z", "2027-03-29T21:59:59Z", "2027-03-27", "2027-03-29"),
    ] {
      let times = DeviceCalendar.times(start: at(start), end: at(end), allDay: true, zone: berlin)
      XCTAssertEqual(times as? [String: String], ["first": first, "last": last])
    }
  }
}

/// The folder for automatic backups (#711): whole copies only, never over an
/// older one, and nothing outside the folder.
class BackupFolderTests: XCTestCase {
  private let manager = FileManager.default
  private var root: URL!
  private var files: BackupFolderFiles!
  private var source: URL!

  override func setUpWithError() throws {
    root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let folder = root.appendingPathComponent("Sicherungen", isDirectory: true)
    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    files = BackupFolderFiles(folder)
    source = root.appendingPathComponent("new")
    try Data(repeating: 7, count: 100_000).write(to: source)
  }

  override func tearDownWithError() throws {
    try manager.removeItem(at: root)
  }

  func testACopyComesBackWhole() throws {
    XCTAssertTrue(files.isThere)
    XCTAssertEqual(files.displayName, "Sicherungen")
    try files.write(source, as: "a.famiobackup")
    XCTAssertEqual(try files.list(), ["a.famiobackup"])
    let back = root.appendingPathComponent("back")
    try files.read("a.famiobackup", to: back)
    XCTAssertEqual(try Data(contentsOf: back), try Data(contentsOf: source))
    try files.delete("a.famiobackup")
    XCTAssertEqual(try files.list(), [])
  }

  func testNeverOverAnOlderOne() throws {
    try files.write(source, as: "a.famiobackup")
    let old = try Data(contentsOf: source)
    try Data([1]).write(to: source)
    XCTAssertThrowsError(try files.write(source, as: "a.famiobackup")) {
      XCTAssertEqual(files.code(of: $0), "failed")
    }
    XCTAssertEqual(try files.list(), ["a.famiobackup"])
    let kept = files.folder.appendingPathComponent("a.famiobackup")
    XCTAssertEqual(try Data(contentsOf: kept), old)
  }

  func testOnlyFilesInTheFolder() {
    for name in ["", ".", "..", "../new", "x/y"] {
      XCTAssertThrowsError(try files.delete(name))
    }
    XCTAssertTrue(manager.fileExists(atPath: source.path))
  }

  func testAFolderThatIsGoneIsNotMadeAnew() throws {
    let bin = root.appendingPathComponent(".Trash", isDirectory: true)
    try manager.createDirectory(at: bin, withIntermediateDirectories: true)
    let thrown = bin.appendingPathComponent("Sicherungen", isDirectory: true)
    try manager.moveItem(at: files.folder, to: thrown)
    XCTAssertFalse(files.isThere)
    XCTAssertFalse(BackupFolderFiles(thrown).isThere)
    XCTAssertThrowsError(try files.write(source, as: "a.famiobackup")) {
      XCTAssertEqual(files.code(of: $0), "gone")
    }
    XCTAssertFalse(manager.fileExists(atPath: files.folder.path))
  }
}
