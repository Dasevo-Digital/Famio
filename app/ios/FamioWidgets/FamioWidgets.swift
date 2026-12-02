import ActivityKit
import SwiftUI
import WidgetKit

/// Famio's widgets: for now the Live Activities (#629). A widget for the
/// home screen would join them here.
@main
struct FamioWidgets: WidgetBundle {
  var body: some Widget {
    FamioLiveActivity()
  }
}

/// What runs right now, on the lock screen and in the Dynamic Island. The
/// clock counts by itself; the app changes the rest while it runs.
struct FamioLiveActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: FamioLiveAttributes.self) { context in
      LockScreenView(state: context.state, stale: context.isStale)
        .widgetURL(context.state.url)
        .activitySystemActionForegroundColor(Look(context.state.look).color)
    } dynamicIsland: { context in
      let look = Look(context.state.look)
      return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          Image(systemName: look.symbol)
            .font(.title2)
            .foregroundStyle(look.color)
            .accessibilityHidden(true)
        }
        DynamicIslandExpandedRegion(.trailing) {
          LiveClock(state: context.state)
            .font(.title2.weight(.semibold))
            .foregroundStyle(look.color)
            .multilineTextAlignment(.trailing)
            .frame(maxWidth: 110, alignment: .trailing)
        }
        DynamicIslandExpandedRegion(.bottom) {
          VStack(alignment: .leading, spacing: 2) {
            Text(context.state.title)
              .font(.headline)
              .lineLimit(1)
              .privacySensitive()
            Text(context.state.subtitle)
              .font(.subheadline)
              .foregroundStyle(.secondary)
              .lineLimit(1)
              .privacySensitive()
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      } compactLeading: {
        Image(systemName: look.symbol)
          .foregroundStyle(look.color)
          .accessibilityLabel(context.state.title)
      } compactTrailing: {
        LiveClock(state: context.state)
          .monospacedDigit()
          .multilineTextAlignment(.trailing)
          .frame(maxWidth: 56)
          .foregroundStyle(look.color)
      } minimal: {
        Image(systemName: look.symbol)
          .foregroundStyle(look.color)
          .accessibilityLabel(context.state.title)
      }
      .widgetURL(context.state.url)
      .keylineTint(look.color)
    }
  }
}

/// The lock screen's banner: what runs, since when, and the clock.
struct LockScreenView: View {
  let state: FamioLiveAttributes.ContentState
  let stale: Bool

  var body: some View {
    let look = Look(state.look)
    HStack(spacing: 12) {
      Image(systemName: look.symbol)
        .font(.title2)
        .foregroundStyle(look.color)
        .frame(width: 36)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        // Hidden where the phone hides private data of widgets while
        // locked; names come only if switched on in Famio anyway.
        Text(state.title)
          .font(.headline)
          .lineLimit(1)
          .privacySensitive()
        Text(state.subtitle)
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .lineLimit(2)
          .privacySensitive()
      }
      Spacer(minLength: 8)
      LiveClock(state: state)
        .font(.title2.weight(.semibold))
        .foregroundStyle(look.color)
        .multilineTextAlignment(.trailing)
        .frame(maxWidth: 110, alignment: .trailing)
    }
    .padding(16)
    .opacity(stale ? 0.6 : 1)
  }
}

/// Counts by itself on the phone: up since the start ("1:05:12"), or down
/// to the end, where it stops at 0:00.
struct LiveClock: View {
  let state: FamioLiveAttributes.ContentState

  var body: some View {
    if let end = state.end, end > state.start {
      Text(timerInterval: state.start...end, countsDown: true)
        .monospacedDigit()
    } else {
      Text(timerInterval: state.start...Date.distantFuture, countsDown: false)
        .monospacedDigit()
    }
  }
}

/// Symbol and color of a kind; one neutral look when the phone keeps the
/// contents to itself.
struct Look {
  let symbol: String
  let color: Color

  init(_ name: String) {
    switch name {
    case "sleep":
      symbol = "moon.zzz.fill"
      color = Color(red: 0.86, green: 0.29, blue: 0.49)
    case "breast":
      symbol = "heart.fill"
      color = Color(red: 0.86, green: 0.29, blue: 0.49)
    case "walk":
      symbol = "figure.walk"
      color = Color(red: 0.86, green: 0.29, blue: 0.49)
    case "cooking":
      symbol = "frying.pan.fill"
      color = Color(red: 0.43, green: 0.56, blue: 0.07)
    case "trip":
      symbol = "car.fill"
      color = Color(red: 0.09, green: 0.57, blue: 0.50)
    case "sos":
      symbol = "exclamationmark.triangle.fill"
      color = Color(red: 0.83, green: 0.18, blue: 0.18)
    default:
      symbol = "timer"
      color = Color(red: 0.91, green: 0.61, blue: 0.10)
    }
  }
}

extension FamioLiveAttributes.ContentState {
  var url: URL? { link.flatMap(URL.init(string:)) }
}
