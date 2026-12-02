import Foundation

#if canImport(ActivityKit)
  import ActivityKit

  /// What one of Famio's Live Activities shows (#629): a child's running
  /// timer, a kitchen timer, the phone's emergency alarm or the own way.
  /// Part of the app, which starts, changes and ends them (`famio/live`),
  /// and of the FamioWidgets extension, which draws them.
  ///
  /// Everything shown comes from the app, already in its language and with
  /// only "Famio – Timer läuft" when the phone keeps contents to itself.
  @available(iOS 16.1, *)
  struct FamioLiveAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
      /// "Lena schläft", or "Famio".
      var title: String
      /// "seit 14:05", "Schritt 2 von 4", "Timer läuft seit 14:05".
      var subtitle: String
      /// sleep, breast, walk, cooking, trip, sos or the neutral timer.
      var look: String
      /// The clock counts up from here, or with [end] down to [end].
      var start: Date
      var end: Date?
      /// famio://open?target=…, or nil: Famio opens where it was.
      var link: String?
    }

    /// Famio's id of what runs: "log:<id>", "cook:<slot>", "sos", "trip".
    var key: String
  }
#endif
