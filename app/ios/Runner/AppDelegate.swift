import AVFoundation
import CoreLocation
import EventKit
import PDFKit
import PhotosUI
import Vision
import CryptoKit
import Flutter
import MessageUI
import Security
import UIKit
import UniformTypeIdentifiers
import UserNotifications
import VisionKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Before anything reads the keychain: what a deleted installation left
    // there goes (#501).
    FormerInstall.settle()
    // Also when iOS relaunches the app in the background for a location
    // event: sharing continues without the Flutter UI.
    LocationReporter.shared.resumeIfEnabled()
    // Taps on reminders reach the notifications plugin (#385), which
    // FlutterAppDelegate forwards them to; those of the location service
    // are answered below (#659).
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // The plugin leaves notifications it did not make without an answer:
  // iOS then shows none while Famio is open, and a tap does nothing.
  override func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if let options = NativeNotice.presentation(of: notification.request.content) {
      completionHandler(options)
      return
    }
    super.userNotificationCenter(
      center, willPresent: notification, withCompletionHandler: completionHandler)
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    if let target = NativeNotice.target(of: response.notification.request.content) {
      if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
        OpenedFiles.shared.open(target: target)
      }
      completionHandler()
      return
    }
    super.userNotificationCenter(
      center, didReceive: response, withCompletionHandler: completionHandler)
  }

  override func applicationDidBecomeActive(_ application: UIApplication) {
    super.applicationDidBecomeActive(application)
    LocationReporter.shared.applicationDidBecomeActive()
  }

  override func applicationDidEnterBackground(_ application: UIApplication) {
    super.applicationDidEnterBackground(application)
    LocationReporter.shared.applicationDidEnterBackground()
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "FamioLocation") {
      LocationReporter.shared.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "FamioSos") {
      SosBridge.shared.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "FamioOpenedFiles") {
      OpenedFiles.shared.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "FamioScan") {
      DocumentScanner.shared.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "FamioBackupFolder") {
      BackupFolderBridge.shared.register(with: registrar.messenger())
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "FamioLive") {
      LiveActivityBridge.shared.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "FamioPrivacy") {
      PrivacyCover.shared.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "FamioDeviceCalendar") {
      DeviceCalendar.shared.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "FamioProfile") {
      // When iOS stops opening this build (see ProvisioningProfile).
      let profile = FlutterMethodChannel(
        name: "famio/profile", binaryMessenger: registrar.messenger())
      profile.setMethodCallHandler { call, result in
        switch call.method {
        case "expires":
          result(ProvisioningProfile.expires().map { ISO8601DateFormatter().string(from: $0) })
        case "model":
          // "iPhone", "iPad": iOS 16 and later answer every host name
          // question with "localhost" and keep the device's own name.
          result(UIDevice.current.model)
        case "excludeFromBackup":
          // The local copy opens only with this device's key, which no
          // backup holds: on another phone it would be unreadable (#490).
          if let path = (call.arguments as? [String: Any])?["path"] as? String {
            var url = URL(fileURLWithPath: path)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
          }
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "FamioOcr") {
      // Text in photos (appointments from a letter), on the device.
      let ocr = FlutterMethodChannel(
        name: "famio/ocr", binaryMessenger: registrar.messenger())
      ocr.setMethodCallHandler { call, result in
        let path = (call.arguments as? [String: Any])?["path"] as? String
        let photo = path.flatMap { UIImage(contentsOfFile: $0) }
        var image = photo?.cgImage
        // cgImage holds the pixels as the camera took them: an upright photo
        // lies on its side, and Vision would sort its lines across the page.
        var orientation = photo.map { CGImagePropertyOrientation($0.imageOrientation) } ?? .up
        if call.method == "pdfText", let path {
          // The text layer; scanned letters: the first page as an image.
          guard let document = PDFDocument(url: URL(fileURLWithPath: path)) else {
            result(nil)
            return
          }
          if let text = document.string,
            text.trimmingCharacters(in: .whitespacesAndNewlines).count > 20
          {
            result(text)
            return
          }
          if let page = document.page(at: 0) {
            let box = page.bounds(for: .mediaBox)
            image = page.thumbnail(
              of: CGSize(width: box.width * 2, height: box.height * 2), for: .mediaBox
            ).cgImage
            orientation = .up
          }
        } else if call.method != "recognize" {
          result(FlutterMethodNotImplemented)
          return
        }
        guard let cg = image else {
          result(nil)
          return
        }
        let request = VNRecognizeTextRequest { request, _ in
          let lines = readingOrder(request.results as? [VNRecognizedTextObservation] ?? [])
          DispatchQueue.main.async { result(lines.joined(separator: "\n")) }
        }
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["de-DE", "en-US"]
        request.usesLanguageCorrection = true
        DispatchQueue.global(qos: .userInitiated).async {
          do {
            try VNImageRequestHandler(cgImage: cg, orientation: orientation).perform([request])
          } catch {
            DispatchQueue.main.async { result(nil) }
          }
        }
      }
    }
  }
}

/// Top to bottom, row by row: Vision reports every cell of a table on its
/// own, and sorted by height alone the cells of a row change places.
func readingOrder(_ observations: [VNRecognizedTextObservation]) -> [String] {
  var rows: [[VNRecognizedTextObservation]] = []
  for line in observations.sorted(by: { $0.boundingBox.midY > $1.boundingBox.midY }) {
    if let first = rows.last?.first,
      abs(first.boundingBox.midY - line.boundingBox.midY)
        < min(first.boundingBox.height, line.boundingBox.height) * 0.6
    {
      rows[rows.count - 1].append(line)
    } else {
      rows.append([line])
    }
  }
  return rows.map { row in
    row.sorted { $0.boundingBox.minX < $1.boundingBox.minX }
      .compactMap { $0.topCandidates(1).first?.string }
      .joined(separator: "   ")
  }
}

extension CGImagePropertyOrientation {
  init(_ orientation: UIImage.Orientation) {
    switch orientation {
    case .up: self = .up
    case .upMirrored: self = .upMirrored
    case .down: self = .down
    case .downMirrored: self = .downMirrored
    case .left: self = .left
    case .leftMirrored: self = .leftMirrored
    case .right: self = .right
    case .rightMirrored: self = .rightMirrored
    @unknown default: self = .up
    }
  }
}

/// The keychain outlives the app: deleted and installed again, Famio would
/// find the former installation's session, keys and location access, and
/// signing in again would resume sharing with the old access by itself
/// (#501). The preferences and files go with the app, so their absence
/// tells a new installation; a marker in the preferences remembers that
/// this one was checked. An installation updating to this version has its
/// preferences (`flutter.…`, `famio.…`) or databases already and keeps
/// everything. Accesses of the former installation still valid on the
/// server end there unused (sessions and location access after 90 days),
/// or when removed under "Meine Geräte".
enum FormerInstall {
  static let markerKey = "famio.installed"

  /// The keychain services Famio writes: the Dart vault
  /// (flutter_secure_storage) and the location service.
  static let services = ["flutter_secure_storage_service", "de.status403.famio.location"]

  private static var settled = false
  private static var observers: [NSObjectProtocol] = []

  /// Whether nothing of an earlier start of this installation exists: none
  /// of Famio's own preferences ([preferenceKeys] of the app's domain;
  /// system frameworks may add others) and no file in Application Support.
  static func isNewInstall(preferenceKeys: [String], supportFiles: [String]) -> Bool {
    !preferenceKeys.contains { $0.hasPrefix("flutter.") || $0.hasPrefix("famio.") }
      && !supportFiles.contains { !$0.hasPrefix(".") }
  }

  /// Checks once per installation; at the first launch with readable data.
  static func settle() {
    guard !settled else { return }
    let defaults = UserDefaults.standard
    if defaults.bool(forKey: markerKey) {
      settled = true
      return
    }
    // Before the first unlock after a restart the preferences read as empty
    // and the keychain is locked: decide once they can be read.
    guard UIApplication.shared.isProtectedDataAvailable else {
      waitForData()
      return
    }
    let keys = Array(
      (defaults.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") ?? [:]).keys)
    let support = FileManager.default.urls(
      for: .applicationSupportDirectory, in: .userDomainMask
    ).first
    let files =
      support.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) } ?? []
    if isNewInstall(preferenceKeys: keys, supportFiles: files) {
      // Not removed (the keychain is busy): again when Famio comes to the
      // front, or at the next launch.
      guard forgetKeychain() else {
        waitForData()
        return
      }
      // Nor any location monitoring iOS may still hold for the app.
      LocationReporter.shared.stop()
    }
    defaults.set(true, forKey: markerKey)
    settled = true
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
    observers = []
  }

  private static func waitForData() {
    guard observers.isEmpty else { return }
    let center = NotificationCenter.default
    for name in [
      UIApplication.protectedDataDidBecomeAvailableNotification,
      UIApplication.didBecomeActiveNotification,
    ] {
      observers.append(
        center.addObserver(forName: name, object: nil, queue: .main) { _ in settle() })
    }
  }

  /// Removes Famio's keychain entries; false if one could not be removed.
  static func forgetKeychain() -> Bool {
    services.allSatisfy { service in
      let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
      ]
      let status = SecItemDelete(query as CFDictionary)
      return status == errSecSuccess || status == errSecItemNotFound
    }
  }
}

/// A build installed from a Mac carries the provisioning profile it was
/// signed for; iOS no longer opens the app once it ends (a week after
/// installing with a free developer account). App Store builds have none.
enum ProvisioningProfile {
  static func expires() -> Date? {
    guard
      let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
      let data = try? Data(contentsOf: url),
      let start = data.range(of: Data("<?xml".utf8)),
      let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex)
    else { return nil }
    let plist = data.subdata(in: start.lowerBound..<end.upperBound)
    let dict =
      (try? PropertyListSerialization.propertyList(from: plist, format: nil)) as? [String: Any]
    return dict?["ExpirationDate"] as? Date
  }
}

/// Letters and forms with the camera (`famio/scan`): Apple's document
/// camera finds the page edges and straightens the pages; Famio makes one
/// PDF of them on the device and then uploads it like any file.
final class DocumentScanner: NSObject, VNDocumentCameraViewControllerDelegate {
  static let shared = DocumentScanner()

  private var pending: FlutterResult?
  /// The camera of [pending], while iOS shows it.
  private weak var camera: VNDocumentCameraViewController?

  func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "famio/scan", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "scan" else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.start(result)
    }
  }

  private func start(_ result: @escaping FlutterResult) {
    if pending != nil {
      // One scan at a time; but a camera closed without telling Famio
      // answers nothing any more (#568).
      guard camera?.presentingViewController == nil else {
        result(FlutterError(code: "busy", message: nil, details: nil))
        return
      }
      answer(nil)
    }
    // Not in the simulator, and not on devices without a camera.
    guard VNDocumentCameraViewController.isSupported, let top = Self.topController() else {
      result(FlutterError(code: "unavailable", message: nil, details: nil))
      return
    }
    pending = result
    let camera = VNDocumentCameraViewController()
    camera.delegate = self
    self.camera = camera
    top.present(camera, animated: true)
  }

  /// [controller] is about to close from outside (see PrivacyCover): if it
  /// is the scanner's camera, its scan ends without pages, else Dart would
  /// wait for it for good.
  func closing(_ controller: UIViewController) {
    guard pending != nil, controller === camera else { return }
    answer(nil)
  }

  private func answer(_ value: Any?) {
    let result = pending
    pending = nil
    camera = nil
    result?(value)
  }

  /// What is shown on top in the key window (also for the emergency text).
  static func topController() -> UIViewController? {
    let window = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
      .first { $0.isKeyWindow }
    var top = window?.rootViewController
    while let presented = top?.presentedViewController { top = presented }
    return top
  }

  private func finish(_ value: Any?, _ controller: VNDocumentCameraViewController) {
    controller.dismiss(animated: true)
    answer(value)
  }

  func documentCameraViewController(
    _ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan
  ) {
    let document = PDFDocument()
    for index in 0..<scan.pageCount {
      let image = scan.imageOfPage(at: index)
      let page: PDFPage?
      if #available(iOS 16.0, *) {
        // JPEG instead of the camera's full-size bitmap: a few hundred KB
        // per page.
        page = PDFPage(image: image, options: [.compressionQuality: 0.7])
      } else {
        page = PDFPage(image: image)
      }
      if let page { document.insert(page, at: document.pageCount) }
    }
    let data = document.pageCount > 0 ? document.dataRepresentation() : nil
    finish(data.map { FlutterStandardTypedData(bytes: $0) }, controller)
  }

  func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
    finish(nil, controller)
  }

  func documentCameraViewController(
    _ controller: VNDocumentCameraViewController, didFailWithError error: Error
  ) {
    finish(nil, controller)
  }
}

/// The folder for the automatic backups of Famio without a server
/// (`famio/backup_folder`, #711). Outside its own space iOS lets an
/// app only where the person chose, in the document picker.
/// What Dart keeps of the folder is a bookmark, which finds it again after
/// a restart and carries the permission to use it.
final class BackupFolderBridge: NSObject, UIDocumentPickerDelegate {
  static let shared = BackupFolderBridge()

  /// Copies take a while, and a cloud may be slow to answer.
  private let queue = DispatchQueue(label: "famio.backup-folder", qos: .utility)

  private var pending: FlutterResult?
  /// The picker of [pending], while iOS shows it.
  private weak var picker: UIDocumentPickerViewController?

  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "famio/backup_folder", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return }
      let arguments = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "pick":
        self.pick(title: arguments["title"] as? String, result)
      case "open", "list", "write", "read", "delete":
        self.queue.async {
          let answer = self.answer(call.method, arguments)
          DispatchQueue.main.async { result(answer) }
        }
      case "release":
        // A bookmark holds nothing that would have to be given back.
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func answer(_ method: String, _ arguments: [String: Any]) -> Any? {
    let gone = FlutterError(code: "gone", message: nil, details: nil)
    guard let token = arguments["folder"] as? String, let data = Data(base64Encoded: token)
    else { return gone }
    var stale = false
    guard
      let folder = try? URL(
        resolvingBookmarkData: data, bookmarkDataIsStale: &stale)
    else { return gone }
    let access = folder.startAccessingSecurityScopedResource()
    defer { if access { folder.stopAccessingSecurityScopedResource() } }
    let files = BackupFolderFiles(folder)
    guard files.isThere else { return gone }
    let name = arguments["name"] as? String ?? ""
    do {
      switch method {
      case "open":
        let renewed = stale ? try? Self.bookmark(folder) : nil
        return ["folder": renewed ?? token, "name": files.displayName]
      case "list":
        return try files.list()
      case "write":
        try files.write(URL(fileURLWithPath: arguments["source"] as? String ?? ""), as: name)
      case "read":
        try files.read(name, to: URL(fileURLWithPath: arguments["target"] as? String ?? ""))
      default:
        try files.delete(name)
      }
      return nil
    } catch {
      return FlutterError(
        code: files.code(of: error), message: error.localizedDescription, details: nil)
    }
  }

  private static func bookmark(_ folder: URL) throws -> String {
    try folder.bookmarkData(
      options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil
    ).base64EncodedString()
  }

  /// The chosen folder for Dart, or why it cannot be used.
  private static func chosen(_ folder: URL) -> Any {
    let access = folder.startAccessingSecurityScopedResource()
    defer { if access { folder.stopAccessingSecurityScopedResource() } }
    do {
      return ["folder": try bookmark(folder), "name": BackupFolderFiles(folder).displayName]
    } catch {
      return FlutterError(code: "failed", message: error.localizedDescription, details: nil)
    }
  }

  private func pick(title: String?, _ result: @escaping FlutterResult) {
    if pending != nil {
      // One at a time; one closed without telling Famio answers no more.
      guard picker?.presentingViewController == nil else {
        result(FlutterError(code: "busy", message: nil, details: nil))
        return
      }
      answer(nil)
    }
    guard let top = DocumentScanner.topController() else {
      result(FlutterError(code: "unavailable", message: nil, details: nil))
      return
    }
    pending = result
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
    picker.delegate = self
    self.picker = picker
    top.present(picker, animated: true)
  }

  private func answer(_ value: Any?) {
    let result = pending
    pending = nil
    picker = nil
    result?(value)
  }

  func documentPicker(
    _ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]
  ) {
    answer(urls.first.map(Self.chosen))
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    answer(nil)
  }
}

/// The files of the automatic backups in a folder outside the app (#711).
/// Another app or a cloud may work on them: everything goes through a file
/// coordinator.
struct BackupFolderFiles {
  let folder: URL
  private let manager = FileManager.default

  init(_ folder: URL) { self.folder = folder }

  /// There, and not in the bin, which a bookmark follows as well.
  var isThere: Bool {
    guard !folder.standardizedFileURL.pathComponents.contains(".Trash") else { return false }
    var isFolder: ObjCBool = false
    return manager.fileExists(atPath: folder.path, isDirectory: &isFolder) && isFolder.boolValue
  }

  /// As the Files app or the Finder shows it ("iCloud Drive").
  var displayName: String {
    let name = try? folder.resourceValues(forKeys: [.localizedNameKey]).localizedName
    return name ?? folder.lastPathComponent
  }

  /// The names in it; one iCloud took off the device counts as well.
  func list() throws -> [String] {
    try manager.contentsOfDirectory(atPath: folder.path).map { name in
      name.hasPrefix(".") && name.hasSuffix(".icloud")
        ? String(name.dropFirst().dropLast(".icloud".count)) : name
    }
  }

  /// Copies [source] into it. Until that is done the copy has another name,
  /// so half a one is never taken for a backup.
  func write(_ source: URL, as name: String) throws {
    let target = try file(name)
    try coordinate { coordinator, problem, done in
      coordinator.coordinate(writingItemAt: target, options: .forReplacing, error: problem) { url in
        done {
          let partial = url.appendingPathExtension("partial")
          do {
            try? manager.removeItem(at: partial)
            try manager.copyItem(at: source, to: partial)
            // Fails if there is one of that name: never over a backup.
            try manager.moveItem(at: partial, to: url)
          } catch {
            try? manager.removeItem(at: partial)
            throw error
          }
        }
      }
    }
  }

  /// Copies [name] out of it to [target].
  func read(_ name: String, to target: URL) throws {
    let source = try file(name)
    try coordinate { coordinator, problem, done in
      coordinator.coordinate(readingItemAt: source, options: [], error: problem) { url in
        done { try manager.copyItem(at: url, to: target) }
      }
    }
  }

  func delete(_ name: String) throws {
    let target = try file(name)
    try coordinate { coordinator, problem, done in
      coordinator.coordinate(writingItemAt: target, options: .forDeleting, error: problem) { url in
        done {
          // Where iCloud took it off the device, a stand-in lies there.
          let standIn = folder.appendingPathComponent(".\(name).icloud")
          if !manager.fileExists(atPath: url.path), manager.fileExists(atPath: standIn.path) {
            try manager.removeItem(at: standIn)
          } else {
            try manager.removeItem(at: url)
          }
        }
      }
    }
  }

  /// A file directly in the folder, nothing else.
  private func file(_ name: String) throws -> URL {
    guard !name.isEmpty, !name.contains("/"), name != ".", name != ".." else {
      throw CocoaError(.fileNoSuchFile)
    }
    return folder.appendingPathComponent(name)
  }

  /// Runs one coordinated access: its own error, or the one of the work.
  private func coordinate(
    _ access: (NSFileCoordinator, NSErrorPointer, (() throws -> Void) -> Void) -> Void
  ) throws {
    var problem: NSError?
    var failure: Error?
    access(NSFileCoordinator(), &problem) { work in
      do { try work() } catch { failure = error }
    }
    if let error = problem ?? failure { throw error }
  }

  /// What Dart calls [error] (see backup_folder.dart).
  func code(of error: Error) -> String {
    if !isThere { return "gone" }
    let problem = error as NSError
    guard problem.domain == NSCocoaErrorDomain else { return "failed" }
    switch CocoaError.Code(rawValue: problem.code) {
    case .fileWriteOutOfSpace: return "full"
    case .fileWriteNoPermission, .fileReadNoPermission: return "gone"
    default: return "failed"
    }
  }
}

/// Calendar files opened with Famio from another app ("Öffnen mit" in Mail
/// or Files), what the share sheet handed over ("Teilen an Famio", see
/// ShareInbox) and `famio://open?notice=…` links (ntfy, #385, #578; older
/// servers send `?target=…`), all through
/// `famio/open_file`: kept until Dart takes them.
final class OpenedFiles: NSObject, FlutterSceneLifeCycleDelegate {
  static let shared = OpenedFiles()

  private var channel: FlutterMethodChannel?
  private var pending: (name: String, data: Data)?
  private var pendingTarget: String?

  func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "famio/open_file", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "take":
        let file = self?.pending
        self?.pending = nil
        result(
          file.map { ["name": $0.name, "bytes": FlutterStandardTypedData(bytes: $0.data)] })
      case "takeTarget":
        let target = self?.pendingTarget
        self?.pendingTarget = nil
        result(target)
      case "takeShare":
        result(ShareInbox.take())
      #if targetEnvironment(simulator)
        // Device tests in the simulator only: a link as iOS hands it over,
        // without the system's "Open in Famio?" question, which a simulator
        // without a window cannot answer (integration_test/
        // review_open_test.dart). Not in builds for phones.
        case "debugOpenURL":
          let url = (call.arguments as? String).flatMap(URL.init(string:))
          result(url.map { self?.receive([$0]) ?? false } ?? false)
      #endif
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
    registrar.addSceneDelegate(self)
  }

  // The app was started with a file.
  func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions?
  ) -> Bool {
    _ = receive(connectionOptions?.urlContexts.map(\.url) ?? [])
    return false
  }

  // A file while the app is running.
  func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) -> Bool {
    receive(URLContexts.map(\.url))
  }

  /// A calendar file, not a film: at most this long.
  static let maxCalendarBytes = 10 * 1024 * 1024

  /// The file at [url] if it is at most [limit] bytes long. Its size is
  /// asked before reading, and no more than the limit is read even if the
  /// size is unknown or the file grows meanwhile (#580).
  static func calendarFile(at url: URL, limit: Int = maxCalendarBytes) -> Data? {
    guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
      values.isRegularFile != false
    else { return nil }
    if let size = values.fileSize, size > limit { return nil }
    guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? handle.close() }
    guard let data = try? handle.read(upToCount: limit + 1), data.count <= limit else {
      return nil
    }
    return data
  }

  /// Whether [url] is iOS's copy of a file opened with Famio: without
  /// opening documents in place, iOS copies them into Documents/Inbox.
  static func isInboxCopy(
    _ url: URL,
    documents: URL? = FileManager.default.urls(
      for: .documentDirectory, in: .userDomainMask
    ).first
  ) -> Bool {
    guard url.isFileURL, let documents else { return false }
    let inbox = documents.appendingPathComponent("Inbox", isDirectory: true)
      .resolvingSymlinksInPath().standardizedFileURL.path
    return url.resolvingSymlinksInPath().standardizedFileURL
      .deletingLastPathComponent().path == inbox
  }

  /// Dart opens [target] (a NoticeTarget), at once or when it has started.
  func open(target: String) {
    pendingTarget = target
    channel?.invokeMethod("opened", arguments: nil)
  }

  /// The links taken last, and when: Flutter may hand the same ones over
  /// as well (see SceneDelegate).
  private var lastLinks: (urls: [URL], at: Date)?

  private func receive(_ urls: [URL]) -> Bool {
    if !urls.isEmpty, let last = lastLinks, last.urls == urls,
      Date().timeIntervalSince(last.at) < 2
    {
      return true
    }
    lastLinks = urls.isEmpty ? lastLinks : (urls, Date())
    if let link = urls.first(where: { $0.scheme == "famio" }) {
      switch link.host {
      case "open":
        // Only something to open: Dart checks it and opens nothing else. A
        // link from ntfy names only a stored notification (#578): Dart asks
        // the server what it opens.
        let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems
        let target =
          items?.first(where: { $0.name == "target" })?.value
          ?? items?.first(where: { $0.name == "notice" })?.value.map { "notice:" + $0 }
        guard let target, target.count <= 512 else { return false }
        open(target: target)
        return true
      case "share":
        // The share extension left something in the app group.
        break
      default:
        return false
      }
      channel?.invokeMethod("opened", arguments: nil)
      return true
    }
    guard let url = urls.first(where: \.isFileURL) else { return false }
    let access = url.startAccessingSecurityScopedResource()
    defer { if access { url.stopAccessingSecurityScopedResource() } }
    let data = Self.calendarFile(at: url)
    // iOS put a copy into Documents/Inbox and leaves it there: read (or
    // not readable), it goes (#515).
    if Self.isInboxCopy(url) { try? FileManager.default.removeItem(at: url) }
    guard let data else { return false }
    pending = (url.lastPathComponent, data)
    channel?.invokeMethod("opened", arguments: nil)
    return true
  }
}

/// The emergency button's phone side (`famio/sos`): one fresh position and
/// a siren that also sounds with the ring/silent switch on silent (the
/// "playback" audio category). Calls go through the phone app (tel:) in
/// Dart. iOS lets no app text on its own: without internet `composeSms`
/// shows the prepared text and the person taps "Send" (#605); Dart opens it
/// after the call and closes it with `dismissSms` when the alarm ends.
final class SosBridge: NSObject, CLLocationManagerDelegate,
  MFMessageComposeViewControllerDelegate
{
  static let shared = SosBridge()

  private let manager = CLLocationManager()
  private var fixResults: [FlutterResult] = []
  private var timeout: DispatchWorkItem?
  private var player: AVAudioPlayer?
  /// Answered when the person sent or cancelled the emergency text.
  private var smsResult: FlutterResult?
  /// The emergency text on screen.
  private var composer: MFMessageComposeViewController?

  func register(with registrar: FlutterPluginRegistrar) {
    manager.delegate = self
    manager.desiredAccuracy = kCLLocationAccuracyBest
    let channel = FlutterMethodChannel(
      name: "famio/sos", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return }
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "currentFix":
        self.currentFix(timeoutMs: args?["timeoutMs"] as? Int ?? 20000, result: result)
      case "startSiren":
        if let wav = args?["wav"] as? FlutterStandardTypedData {
          self.startSiren(wav.data)
        }
        result(nil)
      case "stopSiren":
        self.stopSiren()
        result(nil)
      case "composeSms":
        self.composeSms(
          numbers: args?["numbers"] as? [String] ?? [], text: args?["text"] as? String ?? "",
          result: result)
      case "dismissSms":
        self.dismissSms()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// Shows the prepared text to [numbers]; answers true once it was sent,
  /// false when cancelled, failed or not possible here (no SIM or iMessage,
  /// the simulator, a text already open).
  private func composeSms(numbers: [String], text: String, result: @escaping FlutterResult) {
    guard smsResult == nil, composer == nil, !numbers.isEmpty,
      MFMessageComposeViewController.canSendText(),
      let top = DocumentScanner.topController()
    else {
      result(false)
      return
    }
    let composer = MFMessageComposeViewController()
    composer.messageComposeDelegate = self
    composer.recipients = numbers
    composer.body = text
    smsResult = result
    self.composer = composer
    top.present(composer, animated: true) { [weak self] in
      // Ended while it was still coming up: it goes now.
      if self?.composer !== composer { composer.dismiss(animated: true) }
    }
  }

  func messageComposeViewController(
    _ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult
  ) {
    controller.dismiss(animated: true)
    // One closed by dismissSms has answered already.
    guard composer === controller else { return }
    composer = nil
    finishSms(result == .sent)
  }

  /// The alarm ended on this device while its text was open: the text
  /// (name, position, numbers) closes unsent instead of staying over the
  /// app lock.
  private func dismissSms() {
    guard let composer else { return }
    self.composer = nil
    finishSms(false)
    // Still coming up: the presentation's completion closes it.
    if !composer.isBeingPresented { composer.dismiss(animated: true) }
  }

  private func finishSms(_ sent: Bool) {
    let answer = smsResult
    smsResult = nil
    answer?(sent)
  }

  private func currentFix(timeoutMs: Int, result: @escaping FlutterResult) {
    fixResults.append(result)
    guard fixResults.count == 1 else { return }
    let item = DispatchWorkItem { [weak self] in self?.answer(self?.manager.location) }
    timeout = item
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(timeoutMs), execute: item)
    switch manager.authorizationStatus {
    case .notDetermined:
      manager.requestWhenInUseAuthorization()
    case .denied, .restricted:
      answer(nil)
    default:
      manager.requestLocation()
    }
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    guard !fixResults.isEmpty else { return }
    switch manager.authorizationStatus {
    case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
    case .denied, .restricted: answer(nil)
    default: break
    }
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    answer(locations.last)
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    answer(manager.location)
  }

  private func answer(_ location: CLLocation?) {
    timeout?.cancel()
    timeout = nil
    let waiting = fixResults
    fixResults = []
    guard !waiting.isEmpty else { return }
    var value: [String: Any]?
    if let location {
      UIDevice.current.isBatteryMonitoringEnabled = true
      let level = UIDevice.current.batteryLevel
      value = [
        "latitude": location.coordinate.latitude,
        "longitude": location.coordinate.longitude,
        "accuracy": location.horizontalAccuracy >= 0 ? location.horizontalAccuracy : NSNull(),
        "battery": level >= 0 ? Int(level * 100) : NSNull(),
      ]
    }
    for result in waiting { result(value) }
  }

  private func startSiren(_ wav: Data) {
    stopSiren()
    do {
      try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
      try AVAudioSession.sharedInstance().setActive(true)
      let player = try AVAudioPlayer(data: wav)
      player.numberOfLoops = -1
      player.volume = 1
      player.play()
      self.player = player
    } catch {
      NSLog("Famio SOS: Sirene nicht möglich: \(error)")
    }
  }

  private func stopSiren() {
    player?.stop()
    player = nil
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
  }
}

/// Shares the iPhone's position with the family while enabled, like the
/// Android LocationService: it reports to the Famio server itself with a
/// token that can only report positions, also while the app is in the
/// background. In the background it uses significant changes and visits,
/// plus a small "moving fence" around the last position: significant changes
/// only fire after roughly 500 m, the fence already after ~150 m. Continuous
/// location updates run only while the app is visible. iOS relaunches the
/// app after it was closed when the phone moves noticeably.
final class LocationReporter: NSObject, CLLocationManagerDelegate, URLSessionDelegate {
  static let shared = LocationReporter()

  private let manager = CLLocationManager()
  private let defaults = UserDefaults.standard
  private var queue = LocationQueue()
  /// Whether the encrypted file with unsent positions was read back. Before
  /// the first unlock after a reboot it cannot be, and is then not touched.
  private var queueRestored = false
  private var paused = false
  private var requestingRegionFix = false
  /// Keeps the app running while a region-triggered fix is measured.
  private var fixTask: UIBackgroundTaskIdentifier = .invalid
  private var lastFixUpload = Date.distantPast
  private var permissionWaiters: [FlutterResult] = []
  /// For a pending "always" request: whether iOS showed its prompt (the app
  /// goes inactive for it).
  private var awaitingAlways = false
  private var promptShown = false
  /// Counts permission requests, so that the timers of an earlier request
  /// do not answer a later one (#498).
  private var permissionRequest = 0
  private static let diagnosticKeys = [
    "lastFixAt", "lastSuccessfulUploadAt", "lastServerResponseAt",
    "lastServerStatus", "lastErrorAt", "lastError",
  ]
  private lazy var session = URLSession(
    configuration: .ephemeral, delegate: self, delegateQueue: nil)

  private static let regionPrefix = "famio.place."
  /// The moving fence around the last position (see the class comment).
  private static let hereRegionId = "famio.here"
  private static let hereRadius: CLLocationDistance = 150
  /// iOS monitors at most 20 regions per app; one is the moving fence.
  private static let maxRegions = 19
  private static let secretNames = ["url", "token", "pin", "device"]

  private override init() {
    super.init()
    manager.delegate = self
    manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    manager.distanceFilter = 50
    // iOS may pause foreground updates when they are not useful. Background
    // tracking is event based, so it never needs a permanently active GPS.
    manager.pausesLocationUpdatesAutomatically = true
    manager.activityType = .other
    UIDevice.current.isBatteryMonitoringEnabled = true
    let center = NotificationCenter.default
    center.addObserver(
      forName: UIApplication.willResignActiveNotification, object: nil, queue: .main
    ) { [weak self] _ in
      guard let self, self.awaitingAlways else { return }
      self.promptShown = true
    }
    // Back from the prompt: "keep while using" changes nothing, so no
    // authorization callback would answer.
    center.addObserver(
      forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
    ) { [weak self] _ in
      guard let self, self.awaitingAlways, self.promptShown else { return }
      self.answerPermissionWaiters()
    }
  }

  private func key(_ name: String) -> String { "famio.location.\(name)" }
  private var enabled: Bool { defaults.bool(forKey: key("enabled")) }

  /// Background location needs these values before Flutter is running. Keep
  /// them in the Keychain, available after the first unlock but never synced.
  private func secret(_ name: String) -> String? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "de.status403.famio.location",
      kSecAttrAccount as String: name,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var item: CFTypeRef?
    if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
      let data = item as? Data, let value = String(data: data, encoding: .utf8) {
      return value
    }
    // One-time migration from versions that used UserDefaults.
    guard let legacy = defaults.string(forKey: key(name)) else { return nil }
    setSecret(legacy, name: name)
    defaults.removeObject(forKey: key(name))
    return legacy
  }

  private func setSecret(_ value: String?, name: String) {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "de.status403.famio.location",
      kSecAttrAccount as String: name,
    ]
    guard let value else {
      SecItemDelete(query as CFDictionary)
      return
    }
    let attributes: [String: Any] = [
      kSecValueData as String: Data(value.utf8),
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    if SecItemUpdate(query as CFDictionary, attributes as CFDictionary) == errSecItemNotFound {
      SecItemAdd((query.merging(attributes) { _, new in new }) as CFDictionary, nil)
    }
  }

  // MARK: - Flutter channel

  func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "famio/location", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return }
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "status":
        result(self.status())
      case "requestPermission":
        self.requestPermission(background: args["background"] as? Bool ?? false, result: result)
      case "start":
        let wasEnabled = self.enabled
        for name in Self.secretNames {
          self.setSecret(args[name] as? String, name: name)
        }
        if !wasEnabled { self.clearDiagnostics() }
        self.defaults.set(Date().timeIntervalSince1970 * 1000, forKey: self.key("alertsSince"))
        self.defaults.set(true, forKey: self.key("enabled"))
        self.start()
        result(nil)
      case "stop":
        self.stop()
        result(nil)
      case "token":
        result(self.secret("token"))
      case "setRegions":
        self.setRegions(args["regions"] as? [Any] ?? [])
        result(nil)
      case "openBatterySettings":
        result(nil)  // iOS has no per-app battery optimisation.
      case "openAppSettings":
        if let url = URL(string: UIApplication.openSettingsURLString) {
          UIApplication.shared.open(url)
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func permission() -> String {
    switch manager.authorizationStatus {
    case .authorizedAlways: return "always"
    case .authorizedWhenInUse: return "foreground"
    default: return "none"
    }
  }

  private func status() -> [String: Any] {
    var result: [String: Any] = [
      "enabled": enabled,
      "permission": permission(),
      "precise": manager.accuracyAuthorization == .fullAccuracy,
      "locationOn": CLLocationManager.locationServicesEnabled(),
      "batteryUnrestricted": true,
      "notifications": true,
    ]
    for name in Self.diagnosticKeys {
      if let value = defaults.object(forKey: key(name)) { result[name] = value }
    }
    return result
  }

  private func clearDiagnostics() {
    for name in Self.diagnosticKeys { defaults.removeObject(forKey: key(name)) }
  }

  /// First "while using the app", then (a second request) "always", which
  /// sharing needs in the background.
  private func requestPermission(background: Bool, result: @escaping FlutterResult) {
    let before = manager.authorizationStatus
    if !background {
      UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }
    if background ? before == .authorizedAlways || before == .denied : before != .notDetermined {
      result(status())  // Nothing to ask; iOS would not show a prompt.
      return
    }
    permissionWaiters.append(result)
    permissionRequest += 1
    let request = permissionRequest
    if background {
      awaitingAlways = true
      promptShown = false
      manager.requestAlwaysAuthorization()
      // iOS asks for "always" only once per installation; without a prompt
      // nothing would answer (#498).
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
        guard let self, self.permissionRequest == request,
          self.awaitingAlways, !self.promptShown
        else { return }
        self.answerPermissionWaiters()
      }
    } else {
      manager.requestWhenInUseAuthorization()
    }
    // Nor wait forever if iOS decides otherwise.
    DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
      guard let self, self.permissionRequest == request else { return }
      self.answerPermissionWaiters()
    }
  }

  private func answerPermissionWaiters() {
    let waiters = permissionWaiters
    permissionWaiters = []
    awaitingAlways = false
    promptShown = false
    let answer = status()
    for waiter in waiters { waiter(answer) }
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    answerPermissionWaiters()
    if enabled {
      start()
    }
  }

  // MARK: - Positions

  /// Called at every app launch, also when iOS relaunches the app in the
  /// background for a location event.
  func resumeIfEnabled() {
    if enabled { start() }
  }

  /// Continuous GPS is useful while the map is open, but not while Famio is
  /// in the background. The latter is handled by significant changes/visits.
  func applicationDidBecomeActive() {
    if enabled { start() }
  }

  func applicationDidEnterBackground() {
    manager.stopUpdatingLocation()
    manager.showsBackgroundLocationIndicator = false
  }

  private func start() {
    restoreQueue()
    let status = manager.authorizationStatus
    guard status == .authorizedAlways || status == .authorizedWhenInUse else {
      report(state: "denied")
      return
    }
    manager.allowsBackgroundLocationUpdates = status == .authorizedAlways
    // Do not merely hide a continuously-running GPS request. There is none
    // in the background; significant-change and visit monitoring wake us
    // only when iOS has an event to deliver.
    manager.showsBackgroundLocationIndicator = false
    if !paused && UIApplication.shared.applicationState == .active {
      manager.startUpdatingLocation()
    } else {
      manager.stopUpdatingLocation()
    }
    if status == .authorizedAlways {
      // Wakes (and relaunches) the app on bigger moves, even when closed.
      manager.startMonitoringSignificantLocationChanges()
      manager.startMonitoringVisits()
      restoreRegions()
      if let last = manager.location { moveHereFence(to: last) }
    } else {
      manager.stopMonitoringSignificantLocationChanges()
      manager.stopMonitoringVisits()
      stopHereFence()
    }
    report(state: state())
  }

  /// Registers the family places as low-power wake-up regions. A region
  /// event requests exactly one fix; the server still decides whether the
  /// member actually arrived or left based on its normal accuracy rules.
  private func setRegions(_ rawRegions: [Any]) {
    // Keep the configuration for an iOS relaunch caused by a region event.
    defaults.set(rawRegions, forKey: key("regions"))
    guard manager.authorizationStatus == .authorizedAlways else {
      stopFamioRegions()
      return
    }
    let regions = rawRegions.compactMap { raw -> CLCircularRegion? in
      guard let data = raw as? [String: Any],
        let id = data["id"] as? String,
        let lat = (data["lat"] as? NSNumber)?.doubleValue,
        let lon = (data["lon"] as? NSNumber)?.doubleValue,
        let radius = (data["radius"] as? NSNumber)?.doubleValue
      else { return nil }
      let safeRadius = min(max(100, radius), manager.maximumRegionMonitoringDistance)
      return CLCircularRegion(
        center: CLLocationCoordinate2D(latitude: lat, longitude: lon),
        radius: safeRadius,
        identifier: Self.regionPrefix + id)
    }
    let desired = Dictionary(uniqueKeysWithValues: regions.prefix(Self.maxRegions).map {
      ($0.identifier, $0)
    })
    var retainedIds = Set<String>()
    for current in manager.monitoredRegions where current.identifier.hasPrefix(Self.regionPrefix) {
      guard let wanted = desired[current.identifier],
        let existing = current as? CLCircularRegion,
        existing.center.latitude == wanted.center.latitude,
        existing.center.longitude == wanted.center.longitude,
        existing.radius == wanted.radius
      else {
        manager.stopMonitoring(for: current)
        continue
      }
      retainedIds.insert(current.identifier)
    }
    for region in desired.values where !retainedIds.contains(region.identifier) {
      manager.startMonitoring(for: region)
      manager.requestState(for: region)
    }
  }

  private func restoreRegions() {
    setRegions(defaults.array(forKey: key("regions")) ?? [])
  }

  /// Re-centres the moving fence on [location]. Leaving it wakes (or
  /// relaunches) the app for one new fix, which moves the fence again.
  private func moveHereFence(to location: CLLocation) {
    guard manager.authorizationStatus == .authorizedAlways,
      location.horizontalAccuracy >= 0, location.horizontalAccuracy <= 250
    else { return }
    let current = manager.monitoredRegions
      .first { $0.identifier == Self.hereRegionId } as? CLCircularRegion
    if let current,
      CLLocation(latitude: current.center.latitude, longitude: current.center.longitude)
        .distance(from: location) < 30
    {
      return
    }
    let radius = min(Self.hereRadius, manager.maximumRegionMonitoringDistance)
    let region = CLCircularRegion(
      center: location.coordinate, radius: radius, identifier: Self.hereRegionId)
    region.notifyOnEntry = false
    region.notifyOnExit = true
    // Same identifier: replaces the previous fence.
    manager.startMonitoring(for: region)
  }

  private func stopHereFence() {
    for region in manager.monitoredRegions where region.identifier == Self.hereRegionId {
      manager.stopMonitoring(for: region)
    }
  }

  private func stopFamioRegions() {
    for region in manager.monitoredRegions where region.identifier.hasPrefix(Self.regionPrefix) {
      manager.stopMonitoring(for: region)
    }
  }

  func stop() {
    manager.stopUpdatingLocation()
    manager.stopMonitoringSignificantLocationChanges()
    manager.stopMonitoringVisits()
    stopFamioRegions()
    stopHereFence()
    for name in ["enabled", "regions", "alertsSince", "pausedUntil"] + Self.diagnosticKeys {
      defaults.removeObject(forKey: key(name))
    }
    for name in Self.secretNames { setSecret(nil, name: name) }
    queue.clear()
    if let file = queueFile { try? FileManager.default.removeItem(at: file) }
    setSecret(nil, name: "queueKey")
    queueRestored = true
  }

  private func state() -> String {
    let status = manager.authorizationStatus
    if status != .authorizedAlways && status != .authorizedWhenInUse { return "denied" }
    if !CLLocationManager.locationServicesEnabled() { return "off" }
    return "active"
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard enabled, !paused else { return }
    let regionFix = requestingRegionFix
    requestingRegionFix = false
    for location in locations where location.horizontalAccuracy >= 0 {
      add(location)
    }
    if let last = locations.last { moveHereFence(to: last) }
    // At most one upload a minute while moving; a woken app uploads at once,
    // iOS suspends it again within seconds.
    if regionFix || UIApplication.shared.applicationState != .active
      || Date().timeIntervalSince(lastFixUpload) >= 60
    {
      report(state: state())
    }
    endFixTask()
  }

  private func endFixTask() {
    guard fixTask != .invalid else { return }
    UIApplication.shared.endBackgroundTask(fixTask)
    fixTask = .invalid
  }

  func locationManager(_ manager: CLLocationManager, didVisit visit: CLVisit) {
    guard enabled, !paused else { return }
    add(CLLocation(
      coordinate: visit.coordinate, altitude: 0,
      horizontalAccuracy: visit.horizontalAccuracy, verticalAccuracy: -1,
      timestamp: visit.arrivalDate == .distantPast ? Date() : visit.arrivalDate))
    if let last = manager.location { moveHereFence(to: last) }
    report(state: state())
  }

  func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
    requestRegionFix(for: region)
  }

  func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
    requestRegionFix(for: region)
  }

  func locationManager(
    _ manager: CLLocationManager,
    didDetermineState state: CLRegionState,
    for region: CLRegion
  ) {
    if region.identifier == Self.hereRegionId {
      // Already outside the fence when it was (re)registered.
      if state == .outside { requestRegionFix(for: region) }
    } else if state == .inside {
      requestRegionFix(for: region)
    }
  }

  private func requestRegionFix(for region: CLRegion) {
    guard enabled, !paused, !requestingRegionFix,
      region.identifier.hasPrefix(Self.regionPrefix)
        || region.identifier == Self.hereRegionId
    else { return }
    // One temporary request is far cheaper than leaving standard updates on.
    requestingRegionFix = true
    if fixTask == .invalid {
      fixTask = UIApplication.shared.beginBackgroundTask(withName: "famio-fix") { [weak self] in
        self?.requestingRegionFix = false
        self?.endFixTask()
      }
    }
    manager.requestLocation()
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    // Temporary (no fix yet); updates continue.
    requestingRegionFix = false
    endFixTask()
  }

  private func add(_ location: CLLocation) {
    defaults.set(location.timestamp.timeIntervalSince1970 * 1000, forKey: key("lastFixAt"))
    let level = UIDevice.current.batteryLevel
    var fix: [String: Any] = [
      "lat": location.coordinate.latitude,
      "lon": location.coordinate.longitude,
      "acc": location.horizontalAccuracy,
      "at": Int64(location.timestamp.timeIntervalSince1970 * 1000),
    ]
    if level >= 0 { fix["battery"] = Int(level * 100) }
    restoreQueue()
    queue.add(fix)
    persistQueue()
  }

  // MARK: - Offline queue

  /// Unsent positions survive the app being ended, but only encrypted with a
  /// key in the Keychain (this device only), at most 24 hours and 500 fixes,
  /// and the file is deleted as soon as the server has everything.
  private var queueFile: URL? {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
      .appendingPathComponent("famio-location-queue")
  }

  private func queueKey(create: Bool) -> SymmetricKey? {
    if let stored = secret("queueKey"), let data = Data(base64Encoded: stored) {
      return SymmetricKey(data: data)
    }
    guard create else { return nil }
    let key = SymmetricKey(size: .bits256)
    setSecret(key.withUnsafeBytes { Data($0) }.base64EncodedString(), name: "queueKey")
    // The Keychain is unavailable before the first unlock.
    return secret("queueKey") == nil ? nil : key
  }

  private func restoreQueue() {
    guard !queueRestored, let file = queueFile else { return }
    guard FileManager.default.fileExists(atPath: file.path) else {
      queueRestored = true
      return
    }
    // Protected until the first unlock after a reboot: try again later.
    guard let data = try? Data(contentsOf: file) else { return }
    if let key = queueKey(create: false), let fixes = LocationQueue.open(data, key: key) {
      queue.merge(fixes)
    }
    // An unreadable file is replaced with the next save.
    queueRestored = true
  }

  private func persistQueue() {
    restoreQueue()
    guard queueRestored, let file = queueFile else { return }
    queue.prune(Date())
    guard !queue.fixes.isEmpty else {
      try? FileManager.default.removeItem(at: file)
      return
    }
    guard let key = queueKey(create: true),
      let data = LocationQueue.seal(queue.fixes, key: key)
    else { return }
    try? FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    var target = file
    try? target.setResourceValues(values)
  }

  // MARK: - Server

  private func report(state: String) {
    guard let base = secret("url").flatMap(URL.init(string:)),
      let token = secret("token"),
      let url = URL(string: "api/location/report", relativeTo: base)
    else { return }
    restoreQueue()
    // One upload at a time; a report asked for meanwhile follows it.
    guard let batch = queue.beginUpload() else { return }
    if !batch.isEmpty { lastFixUpload = Date() }
    var body: [String: Any] = [
      "fixes": batch,
      "state": state,
      "platform": "ios",
      "alertsSince": defaults.double(forKey: key("alertsSince")),
    ]
    if let device = secret("device") { body["device"] = device }
    var request = URLRequest(url: url, timeoutInterval: 20)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "content-type")
    request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
    request.httpBody = try? JSONSerialization.data(withJSONObject: body)

    // Finish the upload even if iOS puts the app to sleep meanwhile.
    var task: UIBackgroundTaskIdentifier = .invalid
    task = UIApplication.shared.beginBackgroundTask(withName: "famio-location") {
      UIApplication.shared.endBackgroundTask(task)
    }
    session.dataTask(with: request) { [weak self] data, response, error in
      DispatchQueue.main.async {
        defer { UIApplication.shared.endBackgroundTask(task) }
        guard let self else { return }
        let http = response as? HTTPURLResponse
        let accepted = http.map { (200..<300).contains($0.statusCode) } ?? false
        // Removes exactly the positions this upload carried.
        let again = self.queue.finishUpload(confirmed: accepted ? batch : nil)
        self.persistQueue()
        guard let http else {
          self.recordTransferError(error == nil ? "Keine Serverantwort" : "Netzwerkfehler")
          if again { self.report(state: self.state()) }
          return
        }
        self.recordServerResponse(http.statusCode, uploadedPosition: !batch.isEmpty)
        if accepted {
          if let data, let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            self.apply(answer)
          }
        } else if http.statusCode == 401 {
          self.revoked()
          return
        }
        if again { self.report(state: self.state()) }
      }
    }.resume()
  }

  private func recordServerResponse(_ status: Int, uploadedPosition: Bool) {
    let now = Date().timeIntervalSince1970 * 1000
    defaults.set(now, forKey: key("lastServerResponseAt"))
    defaults.set("HTTP \(status)", forKey: key("lastServerStatus"))
    if uploadedPosition && (200..<300).contains(status) {
      defaults.set(now, forKey: key("lastSuccessfulUploadAt"))
    }
    defaults.removeObject(forKey: key("lastErrorAt"))
    defaults.removeObject(forKey: key("lastError"))
  }

  private func recordTransferError(_ message: String) {
    defaults.set(Date().timeIntervalSince1970 * 1000, forKey: key("lastErrorAt"))
    defaults.set(message, forKey: key("lastError"))
  }

  private func apply(_ answer: [String: Any]) {
    let nowPaused = answer["paused"] as? Bool ?? false
    if nowPaused != paused {
      paused = nowPaused
      if paused {
        manager.stopUpdatingLocation()
      } else {
        start()
      }
    }
    showAlerts(answer["alerts"] as? [[String: Any]] ?? [])
  }

  private func showAlerts(_ alerts: [[String: Any]]) {
    var newest = defaults.double(forKey: key("alertsSince"))
    for alert in alerts {
      guard let id = alert["id"] as? String, let text = alert["text"] as? String else { continue }
      newest = max(newest, (alert["at"] as? NSNumber)?.doubleValue ?? 0)
      // Older servers say nothing about the quiet time: loud as before.
      let content = NativeNotice.content(
        title: "Famio", body: text, loud: !(alert["quiet"] as? Bool ?? false))
      UNUserNotificationCenter.current().add(
        UNNotificationRequest(identifier: "place-\(id)", content: content, trigger: nil))
    }
    defaults.set(newest, forKey: key("alertsSince"))
  }

  /// The device was signed out on the server: stop for good.
  private func revoked() {
    stop()
    // In the app's language (de, en, es; see the InfoPlist.strings).
    let texts: [String: (String, String)] = [
      "de": ("Standortfreigabe beendet", "Das Gerät wurde abgemeldet. In Famio neu einschalten."),
      "en": ("Location sharing ended", "The device was signed out. Turn it on again in Famio."),
      "es": (
        "Ubicación compartida terminada",
        "Se ha cerrado la sesión del dispositivo. Vuelve a activarlo en Famio."
      ),
    ]
    let (title, body) = texts[Bundle.main.preferredLocalizations.first ?? "en"] ?? texts["en"]!
    let content = NativeNotice.content(title: title, body: body, loud: false)
    UNUserNotificationCenter.current().add(
      UNNotificationRequest(identifier: "famio-location-revoked", content: content, trigger: nil))
  }

  /// Accepts exactly the server key confirmed in the app (SHA-256 of the
  /// certificate's SubjectPublicKeyInfo, which stays when the server renews
  /// its certificate), as the Android service and the Dart client do.
  func urlSession(
    _ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
  ) {
    let pin = secret("pin")?
      .replacingOccurrences(of: ":", with: "").uppercased()
    guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
      let trust = challenge.protectionSpace.serverTrust, let pin, !pin.isEmpty
    else {
      completionHandler(.performDefaultHandling, nil)
      return
    }
    guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
      let leaf = chain.first
    else {
      completionHandler(.cancelAuthenticationChallenge, nil)
      return
    }
    guard let spki = subjectPublicKeyInfo(SecCertificateCopyData(leaf) as Data) else {
      completionHandler(.cancelAuthenticationChallenge, nil)
      return
    }
    let digest = SHA256.hash(data: spki)
    let actual = digest.map { String(format: "%02X", $0) }.joined()
    if actual == pin {
      completionHandler(.useCredential, URLCredential(trust: trust))
    } else {
      completionHandler(.cancelAuthenticationChallenge, nil)
    }
  }
}

/// Notifications the location service shows itself, also while Famio is
/// closed (#659). They say what tapping them opens, like those the server
/// sends (NoticeTarget), and AppDelegate answers iOS for them.
enum NativeNotice {
  static let targetKey = "famio.target"

  /// [loud]: with sound; not in the member's quiet time.
  static func content(
    title: String, body: String, loud: Bool, target: String = "section:location"
  ) -> UNMutableNotificationContent {
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = body
    content.sound = loud ? .default : nil
    content.userInfo = [targetKey: target]
    return content
  }

  /// What tapping it opens; nil for notifications of the plugin.
  static func target(of content: UNNotificationContent) -> String? {
    content.userInfo[targetKey] as? String
  }

  /// How it appears while Famio is open: silent ones only in the list; nil
  /// for notifications of the plugin.
  static func presentation(of content: UNNotificationContent) -> UNNotificationPresentationOptions? {
    guard target(of: content) != nil else { return nil }
    return content.sound == nil ? [.list] : [.banner, .list, .sound]
  }
}

/// The positions the server has not confirmed yet. Uploads run one at a
/// time, and an answer removes only the positions it actually carried,
/// matched by their time (the server skips duplicates by time as well), so a
/// fix measured during an upload is never dropped.
struct LocationQueue {
  static let maxCount = 500
  /// Older positions are of no use to the family and should not linger.
  static let maxAge: TimeInterval = 24 * 60 * 60

  private(set) var fixes: [[String: Any]] = []
  private(set) var uploading = false
  /// A report was asked for while an upload was running.
  private var again = false

  static func time(_ fix: [String: Any]) -> Int64? { (fix["at"] as? NSNumber)?.int64Value }

  mutating func add(_ fix: [String: Any], now: Date = Date()) {
    fixes.append(fix)
    prune(now)
  }

  /// Adds positions read back from the offline file.
  mutating func merge(_ restored: [[String: Any]], now: Date = Date()) {
    let known = Set(fixes.compactMap(Self.time))
    fixes += restored.filter { Self.time($0).map { !known.contains($0) } ?? false }
    fixes.sort { (Self.time($0) ?? 0) < (Self.time($1) ?? 0) }
    prune(now)
  }

  mutating func prune(_ now: Date) {
    let oldest = Int64((now.timeIntervalSince1970 - Self.maxAge) * 1000)
    fixes.removeAll { (Self.time($0) ?? 0) < oldest }
    if fixes.count > Self.maxCount { fixes.removeFirst(fixes.count - Self.maxCount) }
  }

  /// The positions for the next upload, or nil while one is running; the
  /// report is then repeated once that one has finished.
  mutating func beginUpload() -> [[String: Any]]? {
    guard !uploading else {
      again = true
      return nil
    }
    uploading = true
    return fixes
  }

  /// Ends the running upload; [confirmed] is the batch the server accepted.
  /// Returns whether another report was asked for meanwhile.
  mutating func finishUpload(confirmed batch: [[String: Any]]?) -> Bool {
    if let batch { confirm(batch) }
    uploading = false
    defer { again = false }
    return again
  }

  mutating func confirm(_ batch: [[String: Any]]) {
    let sent = Set(batch.compactMap(Self.time))
    fixes.removeAll { Self.time($0).map(sent.contains) ?? false }
  }

  mutating func clear() {
    fixes = []
    again = false
  }

  static func seal(_ fixes: [[String: Any]], key: SymmetricKey) -> Data? {
    guard let json = try? JSONSerialization.data(withJSONObject: fixes) else { return nil }
    return try? AES.GCM.seal(json, using: key).combined
  }

  static func open(_ data: Data, key: SymmetricKey) -> [[String: Any]]? {
    guard let box = try? AES.GCM.SealedBox(combined: data),
      let json = try? AES.GCM.open(box, using: key)
    else { return nil }
    return try? JSONSerialization.jsonObject(with: json) as? [[String: Any]]
  }
}

/// The DER SubjectPublicKeyInfo inside an X.509 certificate.
func subjectPublicKeyInfo(_ data: Data) -> Data? {
  let der = [UInt8](data)
  func read(_ offset: Int) -> (start: Int, end: Int)? {
    guard offset + 2 <= der.count else { return nil }
    var length = Int(der[offset + 1])
    var start = offset + 2
    if length & 0x80 != 0 {
      let count = length & 0x7f
      guard count > 0, count <= 4, start + count <= der.count else { return nil }
      length = 0
      for i in 0..<count { length = (length << 8) | Int(der[start + i]) }
      start += count
    }
    guard start + length <= der.count else { return nil }
    return (start, start + length)
  }
  guard let cert = read(0), let tbs = read(cert.start) else { return nil }
  var offset = tbs.start
  if der[offset] == 0xA0 {
    guard let version = read(offset) else { return nil }
    offset = version.end
  }
  for _ in 0..<5 {  // serial, algorithm, issuer, validity, subject
    guard let element = read(offset) else { return nil }
    offset = element.end
  }
  guard let spki = read(offset) else { return nil }
  return Data(der[offset..<spki.end])
}

/// The app lock's cover on the iPhone (#512): while Famio is away it lies
/// over everything, also over a document open in iOS's preview, which
/// Flutter's lock screen does not reach, and so over the picture in the app
/// switcher. Back again, Flutter says whether Famio is locked; then what iOS
/// shows of Famio's over it (a document's preview, the share sheet) closes
/// and the lock screen is what remains. Famio's own pickers stay (#568).
final class PrivacyCover: NSObject {
  static let shared = PrivacyCover()

  private static let enabledKey = "famio.privacyCover"
  private var enabled = UserDefaults.standard.bool(forKey: PrivacyCover.enabledKey)
  private var covers: [UIView] = []
  private var fallback: DispatchWorkItem?
  private var channel: FlutterMethodChannel?
  /// When Famio went to the background (for the app lock's delay), on the
  /// clock that runs on while the iPhone sleeps and that nobody can set,
  /// unlike the time of day (#734).
  private var leftAt: UInt64?

  private static func runningClock() -> UInt64 { clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) }

  func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "famio/privacy", binaryMessenger: registrar.messenger())
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "setSecure":
        self?.setEnabled(call.arguments as? Bool ?? false)
        result(nil)
      case "resumed":
        let locked = (call.arguments as? [String: Any])?["locked"] as? Bool ?? false
        self?.resumed(locked: locked)
        result(nil)
      #if targetEnvironment(simulator)
        // Device tests in the simulator only (integration_test/
        // review_cover_test.dart): whether the cover is up and whether
        // something iOS shows lies over Famio. Not in builds for phones.
        case "debugState":
          result([
            "covered": !(self?.covers.isEmpty ?? true),
            "presented": self?.windows.contains {
              $0.rootViewController?.presentedViewController != nil
            } ?? false,
          ])
      #endif
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    NotificationCenter.default.addObserver(
      forName: UIApplication.willResignActiveNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.cover() }
    NotificationCenter.default.addObserver(
      forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
    ) { [weak self] _ in
      if self?.leftAt == nil { self?.leftAt = PrivacyCover.runningClock() }
    }
    NotificationCenter.default.addObserver(
      forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
    ) { [weak self] _ in
      guard let self else { return }
      // Flutter answers with "resumed"; without an answer the cover goes.
      let item = DispatchWorkItem { [weak self] in self?.uncover() }
      self.fallback?.cancel()
      self.fallback = item
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: item)
      let away = self.leftAt.map {
        TimeInterval(PrivacyCover.runningClock() &- $0) / TimeInterval(NSEC_PER_SEC)
      }
      self.leftAt = nil
      if let away, self.enabled, self.flutterHidden { self.cameBack(after: away) }
    }
  }

  /// Something iOS shows lies over Flutter's whole view (a document's
  /// preview, the camera): then Flutter hears nothing of Famio going away
  /// and coming back, and does not answer with "resumed" (#512).
  private var flutterHidden: Bool {
    windows.contains { window in
      guard let root = window.rootViewController else { return false }
      return root.presentedViewController != nil && root.viewIfLoaded?.window == nil
    }
  }

  /// Asks the app lock whether Famio is locked after [away] seconds; if so,
  /// what lies over Famio closes (see closeOverLock) and the lock screen is
  /// what remains.
  private func cameBack(after away: TimeInterval) {
    fallback?.cancel()
    channel?.invokeMethod("cameBack", arguments: ["awayMs": Int(away * 1000)]) {
      [weak self] answer in
      guard let self else { return }
      guard answer as? Bool == true else {
        self.uncover()
        return
      }
      self.closeOverLock { [weak self] in self?.uncover() }
    }
  }

  /// The camera, the scanner, the photo and the file picker: they show
  /// nothing of Famio's, and they answer Famio only when the person is
  /// done with them. Closed from here, they would not answer at all, and
  /// Famio would wait for good (#568). The emergency text belongs to the
  /// running alarm, like the emergency screen over the lock; it closes
  /// (answering Dart) when the alarm ends (#605).
  static func isPicker(_ controller: UIViewController) -> Bool {
    controller is UIImagePickerController || controller is VNDocumentCameraViewController
      || controller is PHPickerViewController || controller is UIDocumentPickerViewController
      || controller is MFMessageComposeViewController
  }

  /// Famio came back locked: closes, in each window, what iOS shows over
  /// Famio from the first that is not a picker on (a document's preview,
  /// the share sheet, anything else), then calls [done]. Pickers below it
  /// stay; after them the lock screen is what remains.
  private func closeOverLock(then done: @escaping () -> Void) {
    let presenters: [UIViewController] = windows.compactMap { window in
      var presenter = window.rootViewController
      while let current = presenter, let shown = current.presentedViewController {
        if !Self.isPicker(shown) { return current }
        presenter = shown
      }
      return nil
    }
    guard !presenters.isEmpty else { return done() }
    let group = DispatchGroup()
    for presenter in presenters {
      // A picker above what closes goes with it: the scanner answers first.
      var above = presenter.presentedViewController
      while let shown = above {
        DocumentScanner.shared.closing(shown)
        above = shown.presentedViewController
      }
      group.enter()
      presenter.dismiss(animated: false) { group.leave() }
    }
    group.notify(queue: .main, execute: done)
  }

  private func setEnabled(_ value: Bool) {
    enabled = value
    UserDefaults.standard.set(value, forKey: PrivacyCover.enabledKey)
    if !value { uncover() }
  }

  private var windows: [UIWindow] {
    UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
      .filter { !$0.isHidden }
  }

  private func cover() {
    guard enabled, covers.isEmpty else { return }
    for window in windows {
      let view = UIView(frame: window.bounds)
      view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      view.backgroundColor = UIColor(named: "LaunchBackground") ?? .systemBackground
      if let image = UIImage(named: "LaunchImage") {
        let icon = UIImageView(image: image)
        icon.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        icon.autoresizingMask = [
          .flexibleLeftMargin, .flexibleRightMargin, .flexibleTopMargin, .flexibleBottomMargin,
        ]
        view.addSubview(icon)
      }
      window.addSubview(view)
      covers.append(view)
    }
  }

  private func uncover() {
    fallback?.cancel()
    fallback = nil
    covers.forEach { $0.removeFromSuperview() }
    covers = []
  }

  private func resumed(locked: Bool) {
    guard locked else { return uncover() }
    closeOverLock { [weak self] in self?.uncover() }
  }
}

/// What the share extension ("Teilen an Famio" in other apps' share sheet)
/// left in the app group for the app: one folder per share with
/// `share.json` (text, subject, files) and the files. Taken one at a time,
/// files copied to the app's temporary folder, where Dart's clean-up finds
/// them; shares older than a day go unread.
enum ShareInbox {
  static var folder: URL? {
    guard let group = Bundle.main.object(forInfoDictionaryKey: "FamioAppGroup") as? String,
      let container = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: group)
    else { return nil }
    return container.appendingPathComponent("Share", isDirectory: true)
  }

  static func take() -> [String: Any]? {
    guard let folder else { return nil }
    return take(from: folder)
  }

  static func take(
    from folder: URL, now: Date = Date(), temporary: URL = FileManager.default.temporaryDirectory
  ) -> [String: Any]? {
    let manager = FileManager.default
    // Shares wait here only until Famio takes them: none of them goes into
    // the device's backup (#580). The share extension marks the folder as
    // well; this covers folders from before.
    keepOutOfBackups(folder)
    let cutoff = now.addingTimeInterval(-24 * 60 * 60)
    let keys: [URLResourceKey] = [.creationDateKey, .isDirectoryKey]
    func entries(_ parent: URL) -> [URL] {
      (try? manager.contentsOfDirectory(
        at: parent, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)) ?? []
    }
    func fresh(_ url: URL) -> Bool {
      guard let values = try? url.resourceValues(forKeys: Set(keys)),
        values.isDirectory == true
      else { return false }
      if let made = values.creationDate, made <= cutoff {
        try? manager.removeItem(at: url)
        return false
      }
      return true
    }
    // Remove abandoned staging directories after the same retention window.
    for stage in entries(folder.appendingPathComponent(".staging")) {
      _ = fresh(stage)
    }
    // Folder names begin with the time they were made.
    for share in entries(folder).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
      guard fresh(share),
        let data = try? Data(contentsOf: share.appendingPathComponent("share.json")),
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      else { continue }
      let target = temporary.appendingPathComponent("shared", isDirectory: true)
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
      let text = json["text"] as? String ?? ""
      guard let files = copyAttachments(json["files"], from: share, to: target),
        !text.isEmpty || !files.isEmpty
      else { continue }
      // Keep the inbox entry intact until every file is ready in the app.
      do {
        try manager.removeItem(at: share)
      } catch {
        try? manager.removeItem(at: target)
        continue
      }
      return ["text": text, "subject": json["subject"] as? String ?? "", "files": files]
    }
    return nil
  }

  static func keepOutOfBackups(_ folder: URL) {
    guard FileManager.default.fileExists(atPath: folder.path) else { return }
    var url = folder
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? url.setResourceValues(values)
  }

  private static func copyAttachments(
    _ value: Any?, from share: URL, to target: URL
  ) -> [[String: String]]? {
    guard let entries = (value ?? []) as? [[String: Any]] else { return nil }
    if entries.isEmpty { return [] }
    let manager = FileManager.default
    do {
      try manager.createDirectory(at: target, withIntermediateDirectories: true)
      return try entries.map { file in
        guard let stored = file["file"] as? String, !stored.isEmpty,
          !stored.contains("/"), ![".", "..", "share.json"].contains(stored)
        else { throw CocoaError(.fileReadCorruptFile) }
        let to = target.appendingPathComponent(stored)
        try manager.copyItem(at: share.appendingPathComponent(stored), to: to)
        return [
          "path": to.path,
          "name": file["name"] as? String ?? stored,
          "mime": file["mime"] as? String ?? "application/octet-stream",
        ]
      }
    } catch {
      try? manager.removeItem(at: target)
      return nil
    }
  }
}

/// The calendars of this iPhone or iPad (`famio/device_calendar`, #691),
/// read only: iOS has no smaller permission that lets an app read (from
/// iOS 17 on "full access"), Famio enters nothing. For the family's server
/// Dart gets nothing but times; `events` with their titles is for Famio
/// without a server, where nothing leaves the device.
final class DeviceCalendar {
  static let shared = DeviceCalendar()

  /// Reading a full calendar takes a moment, and one store is not made for
  /// several threads at once: everything about it happens here.
  private let queue = DispatchQueue(label: "famio.device_calendar", qos: .userInitiated)
  private(set) lazy var store = EKEventStore()
  private var channel: FlutterMethodChannel?
  private var observer: NSObjectProtocol?

  func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "famio/device_calendar", binaryMessenger: registrar.messenger())
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(nil) }
      let arguments = call.arguments as? [String: Any]
      switch call.method {
      case "granted":
        result(Self.granted)
      case "request":
        self.request(result)
      case "calendars":
        self.read(result) { self.calendars() }
      case "busy", "events":
        let ids = arguments?["calendars"] as? [String] ?? []
        let from = Self.date(arguments?["from"])
        let to = Self.date(arguments?["to"])
        let titles = call.method == "events"
        self.read(result) { self.times(of: ids, from: from, to: to, titles: titles) }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  static var granted: Bool {
    let status = EKEventStore.authorizationStatus(for: .event)
    // "Only add events" reads nothing.
    if #available(iOS 17.0, *) { return status == .fullAccess }
    return status == .authorized
  }

  /// Asks once; refused before, iOS answers without asking and Dart points
  /// to the settings.
  private func request(_ result: @escaping FlutterResult) {
    queue.async {
      let answer: (Bool, Error?) -> Void = { granted, _ in
        // A store made before knows nothing of the calendars yet.
        self.queue.async { self.store.reset() }
        DispatchQueue.main.async { result(granted) }
      }
      if #available(iOS 17.0, *) {
        self.store.requestFullAccessToEvents(completion: answer)
      } else {
        self.store.requestAccess(to: .event, completion: answer)
      }
    }
  }

  private func read(_ result: @escaping FlutterResult, _ query: @escaping () -> [[String: Any]]) {
    guard Self.granted else {
      return result(FlutterError(code: "denied", message: nil, details: nil))
    }
    observe()
    queue.async {
      let answer = query()
      DispatchQueue.main.async { result(answer) }
    }
  }

  /// Changes in the calendars, also from another device, while Famio runs.
  private func observe() {
    guard observer == nil else { return }
    observer = NotificationCenter.default.addObserver(
      forName: .EKEventStoreChanged, object: nil, queue: .main
    ) { [weak self] _ in self?.channel?.invokeMethod("changed", arguments: nil) }
  }

  private func calendars() -> [[String: Any]] {
    store.calendars(for: .event).map { calendar in
      [
        "id": calendar.calendarIdentifier,
        "name": calendar.title,
        "account": calendar.source?.title ?? "",
        "birthdays": calendar.type == .birthday,
      ]
    }
  }

  func times(of ids: [String], from: Date, to: Date, titles: Bool) -> [[String: Any]] {
    let wanted = Set(ids)
    let calendars = store.calendars(for: .event).filter {
      wanted.contains($0.calendarIdentifier)
    }
    // With none, iOS would take all of them.
    guard !calendars.isEmpty, from < to else { return [] }
    let predicate = store.predicateForEvents(withStart: from, end: to, calendars: calendars)
    return store.events(matching: predicate).compactMap { event in
      let declined =
        event.attendees?.contains {
          $0.isCurrentUser && $0.participantStatus == .declined
        } ?? false
      // Cancelled, declined or marked as free: it keeps nobody busy. Without
      // a server the owner sees all of it, also what takes no time.
      if event.status == .canceled || declined || (event.availability == .free && !titles) {
        return nil
      }
      var entry = Self.times(start: event.startDate, end: event.endDate, allDay: event.isAllDay)
      if titles {
        entry["title"] = event.title ?? ""
        entry["free"] = event.availability == .free
      }
      return entry
    }
  }

  /// When an appointment is, for Dart: `start` and `end` in ms, or `first`
  /// and `last` day of an all-day one, which iOS keeps as times of the
  /// device's zone: the end is the last day's last second or the midnight
  /// after it.
  static func times(
    start: Date, end: Date, allDay: Bool, zone: TimeZone = .current
  ) -> [String: Any] {
    guard allDay else {
      return ["start": milliseconds(start), "end": milliseconds(max(start, end))]
    }
    let last = end > start ? end.addingTimeInterval(-1) : start
    return ["first": day(start, in: zone), "last": day(last, in: zone)]
  }

  private static func day(_ date: Date, in zone: TimeZone) -> String {
    // Not the device's calendar, which may count other years.
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
  }

  private static func milliseconds(_ date: Date) -> Int {
    Int((date.timeIntervalSince1970 * 1000).rounded())
  }

  private static func date(_ milliseconds: Any?) -> Date {
    Date(timeIntervalSince1970: ((milliseconds as? NSNumber)?.doubleValue ?? 0) / 1000)
  }
}
