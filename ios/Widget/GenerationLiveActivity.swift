import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit
import UIKit

@main
struct PocketRisuWidgetBundle: WidgetBundle {
    var body: some Widget {
        GenerationLiveActivity()
    }
}

struct GenerationLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: GenerationAttributes.self) { context in
            LockScreenView(context: context)
                .activityBackgroundTint(Color.black.opacity(0.88))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(context.attributes.deepLinkURL)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Portrait(state: context.state, size: 32)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !context.state.isFinished { StopButton(id: context.attributes.jobId) }
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 2) {
                        Text(context.state.heading).lineLimit(1).font(.subheadline.bold())
                        if !context.state.hidden {
                            HStack(spacing: 5) {
                                Text(context.state.phase.title)
                                if !context.state.isFinished { ElapsedText(context: context) }
                            }.font(.caption2.monospacedDigit()).foregroundStyle(context.state.phase.tint)
                        }
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if !context.state.hidden { Details(context: context, lines: 2) }
                }
            } compactLeading: {
                Portrait(state: context.state, size: 19)
            } compactTrailing: {
                if context.state.isFinished || context.state.hidden {
                    Text(context.state.phase.short)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(context.state.phase.tint)
                } else {
                    ElapsedText(context: context).font(.caption2.monospacedDigit()).frame(maxWidth: 44)
                }
            } minimal: {
                PhaseIcon(phase: context.state.phase)
            }
            .widgetURL(context.attributes.deepLinkURL)
            .keylineTint(context.state.phase.tint)
        }
    }
}

private extension GenerationAttributes.ContentState {
    var hidden: Bool { statusOnly == true }
    var heading: String {
        if hidden { return phase.title }
        if let title, !title.isEmpty { return title }
        if let model, !model.isEmpty { return model }
        return "RisuLive"
    }
}

private struct Portrait: View {
    let state: GenerationAttributes.ContentState
    let size: CGFloat
    var body: some View {
        if !state.hidden, let data = state.avatar, let image = UIImage(data: data) {
            Image(uiImage: image).resizable().scaledToFill()
                .frame(width: size, height: size).clipShape(Circle())
                .overlay(Circle().stroke(state.phase.tint, lineWidth: 1))
        } else {
            PhaseIcon(phase: state.phase)
        }
    }
}

private struct StopButton: View {
    let id: String
    var body: some View {
        Button(intent: StopGenerationIntent(jobId: id)) {
            Image(systemName: "stop.fill").font(.caption.bold()).padding(9)
                .background(.white.opacity(0.16), in: Circle())
        }.buttonStyle(.plain).accessibilityLabel("생성 중지")
    }
}

private struct LockScreenView: View {
    let context: ActivityViewContext<GenerationAttributes>
    var body: some View {
        let state = context.state
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                if !state.hidden {
                    Portrait(state: state, size: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.heading).font(.headline).lineLimit(1)
                        HStack(spacing: 4) {
                            Text(state.phase.title).foregroundStyle(state.phase.tint)
                            if let model = state.model, !model.isEmpty, model != state.heading {
                                Text("· \(model)").lineLimit(1).foregroundStyle(.white.opacity(0.7))
                            }
                        }.font(.caption)
                    }
                } else {
                    StageBadge(phase: state.phase)
                }
                Spacer(minLength: 4)
                if !state.isFinished {
                    if !state.hidden { ElapsedText(context: context).font(.subheadline.monospacedDigit()) }
                    StopButton(id: context.attributes.jobId)
                }
            }
            if !state.hidden { Details(context: context, lines: 2) }
        }
        .foregroundStyle(.white)
        .padding(16)
        .background(LinearGradient(colors: [state.phase.tint.opacity(0.17), .clear], startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}

private struct Details: View {
    let context: ActivityViewContext<GenerationAttributes>
    let lines: Int
    var body: some View {
        let state = context.state
        VStack(alignment: .leading, spacing: 6) {
            if !state.isFinished && state.phase != .reconnecting {
                HStack(spacing: 4) {
                    ForEach(1...4, id: \.self) { index in
                        Capsule().fill(index <= state.phase.stage ? state.phase.tint : Color.white.opacity(0.2))
                            .frame(height: 4)
                    }
                }.accessibilityLabel("4단계 중 \(state.phase.stage)단계")
            }
            if !state.preview.isEmpty { PreviewText(state: state, lines: lines) }
            if state.isFinished {
                Text(state.summary(since: context.attributes.startedAt)).font(.caption.monospacedDigit())
            } else if state.chars > 0 {
                let speed = state.charsPerSec.map { " · \($0)자/초" } ?? ""
                Text("\(state.chars.formatted())자\(speed)").font(.caption.monospacedDigit())
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct StageBadge: View {
    let phase: GenerationAttributes.ContentState.Phase

    var body: some View {
        HStack(spacing: 6) {
            if phase.isTerminal {
                PhaseIcon(phase: phase)
                    .font(.caption.weight(.semibold))
            } else {
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(phase.tint)
                    .id(phase)
                    .controlSize(.mini)
            }
            Text(phase.title)
                .font(.caption.weight(.semibold))
        }
        .foregroundStyle(phase.tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(phase.tint.opacity(0.18), in: Capsule())
    }
}

private struct PhaseIcon: View {
    let phase: GenerationAttributes.ContentState.Phase

    var body: some View {
        Group {
            switch phase {
            case .preparing: Image(systemName: "doc.text.magnifyingglass")
            case .memory: Image(systemName: "square.stack.3d.up")
            case .waiting: Image(systemName: "ellipsis.bubble")
            case .thinking: Image(systemName: "brain")
            case .writing: Image(systemName: "text.bubble")
            case .extras: Image(systemName: "wand.and.stars")
            case .reconnecting: Image(systemName: "arrow.clockwise")
            case .done: Image(systemName: "checkmark.circle.fill")
            case .failed: Image(systemName: "exclamationmark.triangle.fill")
            case .stopped: Image(systemName: "stop.circle.fill")
            }
        }
        .foregroundStyle(phase.tint)
        .symbolEffect(.pulse, isActive: !phase.isTerminal)
    }
}

/// Counts up by itself on the device: it keeps moving even when the app is
/// frozen and cannot send updates.
private struct ElapsedText: View {
    let context: ActivityViewContext<GenerationAttributes>

    var body: some View {
        if let end = context.state.endedAt {
            Text(Duration.seconds(max(0, end.timeIntervalSince(context.attributes.startedAt)))
                .formatted(.time(pattern: .minuteSecond)))
        } else {
            Text(timerInterval: context.attributes.startedAt...Date.distantFuture, countsDown: false)
                .multilineTextAlignment(.trailing)
        }
    }
}

private struct PreviewText: View {
    let state: GenerationAttributes.ContentState
    let lines: Int

    var body: some View {
        let collapsed = state.preview
            .replacingOccurrences(of: "\\s*\\n\\s*", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // SwiftUI's .truncationMode(.head) is unreliable on multi-line Text, so
        // trim to the newest ~120 characters ourselves.
        let text = collapsed.count > 120 ? "…" + String(collapsed.suffix(119)) : collapsed
        let showPreview = (state.phase == .writing || state.phase == .extras || state.isFinished) && !text.isEmpty
        if showPreview {
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.88))
                .lineLimit(lines)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if !state.isFinished {
            Text(state.phase.placeholderMessage)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private extension Color {
    // PocketRisu DefaultChatScreen.svelte .chat-process-stage-1..4 exact colors
    static let pocketRisuBlue = Color(red: 0.376, green: 0.647, blue: 0.980)   // #60A5FA
    static let pocketRisuRose = Color(red: 0.859, green: 0.153, blue: 0.467)   // #DB2777
    static let pocketRisuTeal = Color(red: 0.204, green: 0.827, blue: 0.600)   // #34D399
    static let pocketRisuPurple = Color(red: 0.545, green: 0.361, blue: 0.965) // #8B5CF6
    static let pocketRisuDone = Color(red: 0.133, green: 0.773, blue: 0.369)   // #22C55E
    static let pocketRisuFail = Color(red: 0.937, green: 0.267, blue: 0.267)   // #EF4444
}

private extension GenerationAttributes {
    var deepLinkURL: URL? {
        var comps = URLComponents()
        comps.scheme = "pocketrisu"
        comps.host = "open"
        comps.queryItems = [URLQueryItem(name: "jobId", value: jobId)]
        return comps.url
    }
}

private extension GenerationAttributes.ContentState.Phase {
    var isTerminal: Bool { self == .done || self == .failed || self == .stopped }

    var title: String {
        switch self {
        case .preparing: "준비 중"
        case .memory: "메모리 처리"
        case .waiting: "응답 대기"
        case .thinking: "생각 중"
        case .writing: "응답 생성 중"
        case .extras: "후처리 중"
        case .reconnecting: "재연결 중"
        case .done: "응답 완료"
        case .failed: "생성 실패"
        case .stopped: "중지됨"
        }
    }

    var placeholderMessage: String {
        switch self {
        case .preparing: "프롬프트와 로어북을 준비하는 중이에요…"
        case .memory: "메모리(기억)를 정리하는 중이에요…"
        case .thinking: "모델이 생각하는 중이에요…"
        case .extras: "Lightboard 후처리를 진행하는 중이에요…"
        case .reconnecting: "페이지를 다시 불러오는 중이에요…"
        default: "응답을 기다리는 중이에요…"
        }
    }

    var stage: Int {
        switch self {
        case .preparing: 1
        case .memory: 2
        case .extras: 4
        default: 3
        }
    }

    var short: String {
        switch self {
        case .done: "완료"
        case .failed: "실패"
        case .stopped: "중지"
        case .writing: "생성"
        case .waiting: "대기"
        case .thinking: "생각"
        case .memory: "메모리"
        case .extras: "후처리"
        case .preparing: "준비"
        case .reconnecting: "재연결"
        }
    }

    var tint: Color {
        switch self {
        case .preparing, .reconnecting: .pocketRisuBlue
        case .memory: .pocketRisuRose
        case .waiting, .thinking, .writing: .pocketRisuTeal
        case .extras: .pocketRisuPurple
        case .done: .pocketRisuDone
        case .failed: .pocketRisuFail
        case .stopped: .gray
        }
    }
}
