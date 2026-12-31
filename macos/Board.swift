import AppKit
import SwiftUI

extension Phase {
    var color: Color {
        switch self {
        case .running: return .indigo
        case .blocked: return .orange
        case .waiting: return .purple
        case .stopped: return .secondary
        case .done: return .green
        }
    }

    var symbol: String {
        switch self {
        case .running: return "circle.dotted"
        case .blocked: return "exclamationmark.triangle.fill"
        case .waiting: return "person.crop.circle.badge.questionmark"
        case .stopped: return "stop.circle.fill"
        case .done: return "checkmark.circle.fill"
        }
    }
}

struct Banner: View {
    let record: TaskRecord
    var show: () -> Void
    var dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Button(action: show) {
                HStack(alignment: .top, spacing: 11) {
                    Image(systemName: record.phase.symbol)
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(record.phase.color)
                        .frame(width: 26, height: 30)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("任务" + record.phase.label)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(record.phase.color)
                        Text(record.title)
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(2)
                        Text(record.note.isEmpty ? record.headline : record.note)
                            .font(.system(size: 12))
                            .lineLimit(3).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            CloseButton(action: dismiss)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(13)
        .background(record.phase.color.opacity(0.09), in: RoundedRectangle(cornerRadius: 13))
    }
}

struct CloseButton: View {
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                .frame(width: 21, height: 21)
                .foregroundStyle(.secondary)
                .background(.secondary.opacity(0.12), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("收起")
        .accessibilityLabel("收起")
    }
}

struct TaskCard: View {
    let record: TaskRecord
    let detailed: Bool
    let hasBanner: Bool
    var toggle: () -> Void

    private var description: String {
        if record.phase == .stopped { return "本轮任务已停止" }
        if record.phase.needsAttention && !hasBanner {
            return record.note.isEmpty ? record.headline : record.note
        }
        return record.currentStep
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: toggle) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Text(record.title).font(.system(size: 14, weight: .semibold))
                            .lineLimit(detailed ? nil : 2)
                        Spacer(minLength: 1)
                        Text(record.progressLabel)
                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                            .foregroundStyle(record.phase.color).monospacedDigit()
                    }
                    if !record.steps.isEmpty {
                        GeometryReader { bounds in
                            Capsule().fill(.secondary.opacity(0.13))
                            Capsule().fill(record.phase.color)
                                .frame(width: bounds.size.width * CGFloat(record.completed) / CGFloat(record.steps.count))
                        }
                        .frame(height: 5)
                        .accessibilityLabel("进度 " + record.progressLabel)
                    }
                    HStack(spacing: 5) {
                        Image(systemName: record.phase.symbol).foregroundStyle(record.phase.color)
                        Text(record.phase.label).foregroundStyle(record.phase.color)
                        Text("· " + record.source).foregroundStyle(.secondary)
                        if !record.steps.isEmpty { Text("\(record.completed)/\(record.steps.count)").foregroundStyle(.secondary) }
                        Spacer()
                        Label("右滑", systemImage: "arrow.right").foregroundStyle(.tertiary)
                        Text(record.time, style: .time).foregroundStyle(.secondary)
                        Image(systemName: detailed ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                    }.font(.system(size: 11.5, weight: .medium)).monospacedDigit()
                    Text(description).foregroundStyle(.primary)
                        .lineLimit(detailed ? nil : 2)
                        .font(.system(size: 12.5)).multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(detailed ? "收起步骤" : "展开步骤")
            if detailed {
                if !record.note.isEmpty && record.note != description {
                    Text(record.note).foregroundStyle(.secondary)
                }
                Divider()
                ForEach(record.steps.indices, id: \.self) { index in
                    let done = index < record.completed
                    let current = !record.phase.finished && index == record.completed
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Image(systemName: done ? "checkmark.circle.fill" : current ? "circle.inset.filled" : "circle")
                            .foregroundStyle(done ? Color.green : current ? record.phase.color : Color.secondary)
                        Text(record.steps[index]).foregroundStyle(current ? record.phase.color : Color.secondary)
                    }
                }
            }
        }
        .font(.system(size: 12))
        .padding(13)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.87),
                    in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13).stroke(.primary.opacity(0.05), lineWidth: 1))
    }
}

private struct WindowHandle: NSViewRepresentable {
    let moving: (Bool) -> Void

    final class Surface: NSView {
        var moving: ((Bool) -> Void)?
        private var anchor: CGPoint?
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .openHand)
        }
        override func mouseDown(with event: NSEvent) {
            anchor = event.locationInWindow
            moving?(true)
        }
        override func mouseDragged(with event: NSEvent) {
            guard let anchor, let window else { return }
            let cursor = window.convertPoint(toScreen: event.locationInWindow)
            window.setFrameOrigin(CGPoint(x: cursor.x - anchor.x, y: cursor.y - anchor.y))
        }
        override func mouseUp(with event: NSEvent) {
            guard anchor != nil else { return }
            anchor = nil
            moving?(false)
        }
    }

    func makeNSView(context: Context) -> Surface {
        let surface = Surface()
        surface.toolTip = "按住拖动，可移到另一台显示器"
        return surface
    }

    func updateNSView(_ view: Surface, context: Context) { view.moving = moving }
}

struct PanelChoice {
    let name: String
    let position: PanelPlacement
    let selected: Bool
}

struct Board: View {
    let viewState: Presentation
    let offline: Bool
    let maxHeight: CGFloat
    var close: () -> Void
    var toggleDetail: (String) -> Void
    var openNotice: () -> Void
    var dismissNotice: () -> Void
    var moving: (Bool) -> Void = { _ in }
    var showPositions: () -> Void = {}
    var corners: [PanelChoice] = []
    var displays: [PanelChoice] = []
    var choosePosition: (PanelPlacement) -> Void = { _ in }
    var hidden: [TaskRecord] = []
    var inHistory = false
    var undoText: String?
    var stopPrompt: StopPrompt?
    var actions = CardActions()
    var answerStop: () -> Void = {}
    @ViewState private var opened: String?

    private var positionPicker: some View {
        VStack(spacing: 7) {
            HStack(spacing: 8) {
                ForEach(corners, id: \.name) { corner in
                    Button { choosePosition(corner.position) } label: {
                        Label(corner.name, systemImage: corner.position.horizontal == 0 ? "arrow.up.left" : "arrow.up.right")
                            .frame(maxWidth: .infinity).padding(.vertical, 7)
                            .background(Color.indigo.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .foregroundStyle(Color.indigo)
                }
            }
            ForEach(displays, id: \.name) { display in
                Button { choosePosition(display.position) } label: {
                    HStack {
                        Image(systemName: "display").foregroundStyle(.secondary)
                        Text(display.name).lineLimit(1)
                        Spacer()
                        if display.selected { Image(systemName: "checkmark").foregroundStyle(Color.indigo) }
                    }
                    .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(display.name)
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 12.5, weight: .medium))
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
    }

    private var cards: [TaskRecord] {
        if inHistory { return hidden }
        return viewState.overview?.cards(detailID: viewState.detailID) ?? []
    }

    private var rows: some View {
        VStack(spacing: 8) {
            ForEach(cards) { record in
                if inHistory {
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(record.title).fontWeight(.medium).lineLimit(2)
                            Text(record.phase.label + " · " + record.progressLabel)
                                .font(.caption).foregroundStyle(record.phase.color)
                        }
                        Spacer()
                        Button("恢复") { actions.restore(record.id) }
                            .accessibilityLabel("恢复「" + record.title + "」")
                    }
                    .padding(13)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 13))
                } else {
                    SwipeCard(record: record, detailed: record.id == viewState.detailID,
                              hasBanner: viewState.notice?.id == record.id, actions: actions,
                              toggle: { toggleDetail(record.id) }, opened: $opened)
                }
            }
        }
    }

    private var heading: String {
        if inHistory { return "隐藏与归档" }
        guard let overview = viewState.overview else { return "任务时间线" }
        if overview.active.isEmpty { return overview.recent.isEmpty ? "任务时间线" : "最近完成" }
        return "任务时间线 · \(overview.active.count) 项"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let record = viewState.notice {
                Banner(record: record, show: openNotice, dismiss: dismissNotice)
            }
            if viewState.expanded {
                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "list.bullet.indent")
                            .font(.system(size: 14, weight: .bold)).foregroundStyle(Color.indigo)
                        Text(heading).font(.system(size: 14, weight: .semibold))
                        Spacer()
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(.tertiary)
                    }
                    .frame(height: 28)
                    .overlay(WindowHandle(moving: moving))
                    if !hidden.isEmpty {
                        Button(action: actions.history) {
                            Label(inHistory ? "返回" : String(hidden.count), systemImage: inHistory ? "chevron.left" : "tray.full")
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 7).frame(height: 24)
                                .background(Color.indigo.opacity(0.1), in: Capsule())
                                .foregroundStyle(Color.indigo)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(inHistory ? "返回任务" : "隐藏与归档")
                        .help(inHistory ? "返回任务" : "查看或恢复已隐藏、已归档的任务")
                    }
                    Button(action: showPositions) {
                        Image(systemName: "display")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(corners.isEmpty ? Color.secondary : Color.indigo)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("移动到角落或其他显示器")
                    .accessibilityLabel("移动浮窗")
                    CloseButton(action: close)
                }.padding(.horizontal, 5)
                if !corners.isEmpty { positionPicker }
                if let stopPrompt {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(stopPrompt.title).fontWeight(.semibold).lineLimit(2)
                        Text(stopPrompt.message).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Spacer()
                            Button("知道了", action: answerStop)
                        }
                    }
                    .font(.system(size: 12.5)).padding(12)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
                }
                if offline {
                    Label("正在重新连接任务目录", systemImage: "arrow.clockwise")
                        .font(.system(size: 12)).foregroundStyle(.secondary).padding(8)
                }
                if cards.isEmpty && !offline {
                    Text("当前没有进行中的任务").foregroundStyle(.secondary).padding(10)
                } else {
                    ViewThatFits(in: .vertical) {
                        rows.fixedSize(horizontal: false, vertical: true)
                        ScrollView { rows }
                    }.frame(maxHeight: maxHeight)
                }
                if let undoText {
                    HStack {
                        Text(undoText).lineLimit(1)
                        Spacer()
                        Button("撤销", action: actions.undo).buttonStyle(.plain)
                            .fontWeight(.semibold).foregroundStyle(Color(red: 0.79, green: 0.81, blue: 1))
                    }
                    .font(.system(size: 13)).padding(.horizontal, 13).frame(height: 38)
                    .foregroundStyle(.white)
                    .background(Color(red: 0.17, green: 0.18, blue: 0.25), in: RoundedRectangle(cornerRadius: 11))
                }
            }
        }
        .padding(10)
        .frame(width: 352)
        .overlay(alignment: .top) {
            if !viewState.expanded {
                Capsule().fill(.secondary.opacity(0.3))
                    .frame(width: 32, height: 3)
                    .frame(maxWidth: .infinity).frame(height: 12)
                    .overlay(WindowHandle(moving: moving))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(.thickMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(.primary.opacity(0.11), lineWidth: 1))
        .environment(\.locale, Locale(identifier: "zh_CN"))
    }
}
