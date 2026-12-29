import ActivityKit
import AlarmKit
import SwiftUI
import WidgetKit

@available(iOS 26.0, *)
public struct SystemAlarmLiveActivity: Widget {
  public init() {}

  public var body: some WidgetConfiguration {
    ActivityConfiguration(for: AlarmAttributes<SystemAlarmMetadata>.self) { context in
      AlarmLockScreenView(context: context)
        .activityBackgroundTint(.black)
        .activitySystemActionForegroundColor(.white)
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          AlarmActivityTitle(
            metadataTitle: context.attributes.metadata?.title,
            fallback: context.attributes.presentation.alert.title
          )
          .font(.headline)
          .lineLimit(2)
        }
        DynamicIslandExpandedRegion(.trailing) {
          AlarmModeLabel(state: context.state)
        }
        DynamicIslandExpandedRegion(.bottom) {
          AlarmModeDetail(state: context.state, metadata: context.attributes.metadata)
        }
      } compactLeading: {
        Image(systemName: "alarm.fill")
      } compactTrailing: {
        AlarmModeLabel(state: context.state)
      } minimal: {
        Image(systemName: "alarm.fill")
      }
      .keylineTint(.orange)
    }
  }
}

@available(iOS 26.0, *)
private struct AlarmLockScreenView: View {
  let context: ActivityViewContext<AlarmAttributes<SystemAlarmMetadata>>

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      AlarmActivityTitle(
        metadataTitle: context.attributes.metadata?.title,
        fallback: context.attributes.presentation.alert.title
      )
      .font(.headline)
      if let body = context.attributes.metadata?.body, !body.isEmpty {
        Text(body).font(.subheadline).foregroundStyle(.secondary)
      }
      AlarmModeDetail(state: context.state, metadata: context.attributes.metadata)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding()
  }
}

@available(iOS 26.0, *)
private struct AlarmActivityTitle: View {
  let metadataTitle: String?
  let fallback: LocalizedStringResource

  @ViewBuilder
  var body: some View {
    if let metadataTitle {
      Text(metadataTitle)
    } else {
      Text(fallback)
    }
  }
}

@available(iOS 26.0, *)
private struct AlarmModeLabel: View {
  let state: AlarmPresentationState

  var body: some View {
    switch state.mode {
    case .countdown:
      Image(systemName: "timer")
    case .paused:
      Image(systemName: "pause.fill")
    case .alert:
      Image(systemName: "alarm.fill")
    @unknown default:
      Image(systemName: "alarm")
    }
  }
}

@available(iOS 26.0, *)
private struct AlarmModeDetail: View {
  let state: AlarmPresentationState
  let metadata: SystemAlarmMetadata?

  var body: some View {
    switch state.mode {
    case .countdown(let countdown):
      VStack(alignment: .leading, spacing: 4) {
        Text(metadata?.title ?? "Alarm")
          .font(.subheadline.weight(.semibold))
        Text(timerInterval: countdown.startDate...countdown.fireDate, countsDown: true)
          .font(.title2.monospacedDigit())
          .fontWeight(.bold)
          .multilineTextAlignment(.leading)
      }
    case .paused:
      Label(metadata?.title ?? "Alarm paused", systemImage: "pause.fill")
        .font(.headline)
    case .alert:
      Label(metadata?.title ?? "Alarm", systemImage: "alarm.fill")
        .font(.headline)
    @unknown default:
      Text(metadata?.title ?? "Alarm")
    }
  }
}
