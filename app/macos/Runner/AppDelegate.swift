import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  // "Öffnen mit Famio" in the Finder, also when Famio is not running yet.
  override func application(_ application: NSApplication, open urls: [URL]) {
    OpenedFiles.shared.receive(urls)
  }
}

/// The folder for the automatic backups of Famio without a server
/// (`famio/backup_folder`, #711). The sandbox lets the app
/// only into folders the person chose in the open panel.
/// What Dart keeps of the folder is a bookmark, which finds it again after
/// a restart and carries the permission to use it.
final class BackupFolderBridge: NSObject {
  static let shared = BackupFolderBridge()

  /// Copies take a while, and a cloud may be slow to answer.
  private let queue = DispatchQueue(label: "famio.backup-folder", qos: .utility)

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
        resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil,
        bookmarkDataIsStale: &stale)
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
      options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil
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
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.allowsMultipleSelection = false
    panel.message = title ?? ""
    let done = { (answer: NSApplication.ModalResponse) in
      result(answer == .OK ? panel.url.map(Self.chosen) : nil)
    }
    if let window = NSApp.mainWindow {
      panel.beginSheetModal(for: window, completionHandler: done)
    } else {
      panel.begin(completionHandler: done)
    }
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

/// Calendar files opened with Famio (`famio/open_file`): kept until Dart
/// takes them.
final class OpenedFiles {
  static let shared = OpenedFiles()

  private var channel: FlutterMethodChannel?
  private var pending: (name: String, data: Data)?

  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "famio/open_file", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "take" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let file = self?.pending
      self?.pending = nil
      result(
        file.map { ["name": $0.name, "bytes": FlutterStandardTypedData(bytes: $0.data)] })
    }
    self.channel = channel
  }

  func receive(_ urls: [URL]) {
    guard let url = urls.first(where: \.isFileURL),
      let data = try? Data(contentsOf: url),
      data.count <= 10 * 1024 * 1024
    else { return }
    pending = (url.lastPathComponent, data)
    channel?.invokeMethod("opened", arguments: nil)
  }
}
