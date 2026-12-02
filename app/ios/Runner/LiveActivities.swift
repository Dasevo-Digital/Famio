import Flutter
import Foundation

#if canImport(ActivityKit)
  import ActivityKit
#endif

/// `famio/live`: what runs right now on the lock screen and in the Dynamic
/// Island (#629), drawn by the FamioWidgets extension.
///
/// There is no Apple push for Famio: the app itself starts, changes and
/// ends them while it runs. iOS starts one only while Famio is in front;
/// the clock counts by itself, the stale date only dims what nobody
/// stopped (it ends nothing), and iOS ends each after eight hours. Before
/// iOS 16.2 there are none (every call answers false, "status"
/// "unsupported").
final class LiveActivityBridge: NSObject {
  static let shared = LiveActivityBridge()

  func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "famio/live", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      LiveActivityBridge.handle(call, result: result)
    }
  }

  private static func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    #if canImport(ActivityKit)
      if #available(iOS 16.2, *) {
        FamioLiveActivities.handle(call, result: result)
        return
      }
    #endif
    switch call.method {
    case "active": result([String]())
    case "status": result("unsupported")
    case "supported", "start", "update", "end", "endAll": result(false)
    default: result(FlutterMethodNotImplemented)
    }
  }
}

#if canImport(ActivityKit)
  @available(iOS 16.2, *)
  private enum FamioLiveActivities {
    static func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "supported":
        // Off in the iPhone's settings (Famio → Live-Aktivitäten).
        result(ActivityAuthorizationInfo().areActivitiesEnabled)
      case "status":
        result(ActivityAuthorizationInfo().areActivitiesEnabled ? "on" : "off")
      case "active":
        result(running().map { $0.attributes.key })
      case "start", "update":
        guard let key = args["id"] as? String, !key.isEmpty,
          let content = content(args)
        else {
          result(false)
          return
        }
        // One per thing: a second start changes the one there is.
        if let activity = running().first(where: { $0.attributes.key == key }) {
          Task {
            await activity.update(content)
            DispatchQueue.main.async { result(true) }
          }
          return
        }
        guard call.method == "start", ActivityAuthorizationInfo().areActivitiesEnabled else {
          result(false)
          return
        }
        do {
          _ = try Activity.request(
            attributes: FamioLiveAttributes(key: key), content: content, pushType: nil)
          result(true)
        } catch {
          // Famio is in the background, or too many run at once: the app
          // asks again when it is back in front.
          result(false)
        }
      case "end":
        let key = args["id"] as? String
        end(Activity<FamioLiveAttributes>.activities.filter { $0.attributes.key == key }, result)
      case "endAll":
        end(Activity<FamioLiveAttributes>.activities, result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    /// Those on show: not ended by Famio, the person or iOS.
    static func running() -> [Activity<FamioLiveAttributes>] {
      Activity<FamioLiveAttributes>.activities.filter {
        $0.activityState == .active || $0.activityState == .stale
      }
    }

    /// Times come as milliseconds since 1970.
    static func content(_ args: [String: Any])
      -> ActivityContent<FamioLiveAttributes.ContentState>?
    {
      guard let title = args["title"] as? String,
        let start = (args["start"] as? NSNumber)?.doubleValue
      else { return nil }
      func date(_ ms: Double) -> Date { Date(timeIntervalSince1970: ms / 1000) }
      let state = FamioLiveAttributes.ContentState(
        title: title,
        subtitle: args["subtitle"] as? String ?? "",
        look: args["look"] as? String ?? "timer",
        start: date(start),
        end: (args["end"] as? NSNumber).map { date($0.doubleValue) },
        link: args["link"] as? String)
      return ActivityContent(
        state: state, staleDate: (args["stale"] as? NSNumber).map { date($0.doubleValue) })
    }

    /// Gone from the lock screen at once.
    static func end(_ activities: [Activity<FamioLiveAttributes>], _ result: @escaping FlutterResult) {
      Task {
        for activity in activities {
          await activity.end(nil, dismissalPolicy: .immediate)
        }
        DispatchQueue.main.async { result(true) }
      }
    }
  }
#endif
