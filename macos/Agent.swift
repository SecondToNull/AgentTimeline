import AppKit
import SwiftUI
import OSLog

private final class BoardHost: NSHostingView<Board> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private extension NSScreen {
    var panelBounds: CGRect { visibleFrame.insetBy(dx: 14, dy: 12) }

    var timelineID: String {
        guard let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else {
            return localizedName
        }
        return CFUUIDCreateString(nil, uuid) as String
    }
}

struct PanelPlacement: Codable {
    let display: String
    let horizontal: CGFloat
    let top: CGFloat

    init(display: String, horizontal: CGFloat = 1, top: CGFloat = 0) {
        self.display = display
        self.horizontal = min(1, max(0, horizontal))
        self.top = min(1, max(0, top))
    }

    init(display: String, panel: CGRect, visible: CGRect) {
        self.init(display: display,
                  horizontal: (panel.minX - visible.minX) / max(1, visible.width - panel.width),
                  top: (visible.maxY - panel.maxY) / max(1, visible.height))
    }

    func frame(size: CGSize, in visible: CGRect) -> CGRect {
        // Keep the title at the same height as details open or a banner expires.
        let x = visible.minX + horizontal * max(0, visible.width - size.width)
        let y = visible.maxY - top * visible.height - size.height
        return CGRect(origin: CGPoint(x: x.rounded(), y: max(visible.minY, y.rounded())), size: size)
    }
}

@MainActor
final class TimelineAgent: NSObject, NSApplicationDelegate {
    private let log = Logger(subsystem: "app.agenttimeline.desktop", category: "desktop")
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
    private var poller: DispatchSourceTimer?
    private var state = Presentation()
    private var offline = false
    private var pending: [TaskRecord] = []
    private var expiry: DispatchWorkItem?
    private var dragStart: CGPoint?
    private var showingPositions = false
    private let positionKey = "timelinePanelPlacement"
    private var placement: PanelPlacement?
    private var allRecords = [TaskRecord]()
    private var shelf = TaskShelf()
    private var inHistory = false
    private var undoExpiry: DispatchWorkItem?
    private var stopPrompt: StopPrompt?
    private var sliding = false
    private var pendingRedraw = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        status.autosaveName = "AgentTimeline"
        if let data = UserDefaults.standard.data(forKey: positionKey) {
            placement = try? JSONDecoder().decode(PanelPlacement.self, from: data)
        }
        if let button = status.button {
            button.target = self
            button.action = #selector(pressed)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        }
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.animationBehavior = .none
        panel.isMovable = true
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.title = "任务时间线"
        updateMenu()
        observeTimeline()
    }

    private func observeTimeline() {
        let store = TaskFeed(directory: Bundle.main.bundleURL.deletingLastPathComponent()
            .appendingPathComponent("tasks", isDirectory: true))
        let queue = DispatchQueue(label: "app.agenttimeline.desktop.reader", qos: .utility)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .seconds(2), leeway: .milliseconds(300))
        timer.setEventHandler { [weak self] in
            do {
                if let records = try store.changes() {
                    DispatchQueue.main.async { [weak self] in self?.receive(records) }
                }
            } catch {
                DispatchQueue.main.async { [weak self] in self?.connectionFailed() }
            }
        }
        poller = timer
        timer.resume()
    }

    private func connectionFailed() {
        guard !offline else { return }
        offline = true
        updateMenu()
        updatePanel()
        log.error("Timeline unavailable, retrying")
    }

    func receive(_ records: [TaskRecord]) {
        offline = false
        allRecords = records
        refreshCards(announce: true)
    }

    private func refreshCards(announce: Bool) {
        let records = allRecords.filter { !shelf.hidden.contains($0.id) }
        let previous = state.notice?.id
        let wasVisible = state.expanded
        let alerts = state.apply(records)
        if !announce || inHistory || (wasVisible && !shelf.recent.isEmpty) { state.expanded = true }
        if previous != state.notice?.id { cancelExpiry() }
        pending.removeAll { alert in
            !records.contains { $0.id == alert.id && $0.phase == alert.phase }
        }
        if announce { pending.append(contentsOf: alerts) }
        presentNextNotice()
        updateMenu()
        updatePanel()
        let count = state.overview?.active.count ?? 0
        let percent = state.overview?.percent ?? 0
        log.notice("Updated tasks=\(count, privacy: .public) progress=\(percent, privacy: .public) expanded=\(self.panel.isVisible, privacy: .public) alerts=\(alerts.count, privacy: .public)")
    }

    private func changeSwipe(_ active: Bool) {
        sliding = active
        if !active && pendingRedraw { updatePanel() }
    }

    private func hide(_ record: TaskRecord) {
        guard allRecords.contains(where: { $0.id == record.id }) else { return }
        shelf.hide(record.id)
        stopPrompt = nil
        undoExpiry?.cancel()
        let end = DispatchWorkItem { [weak self] in
            self?.shelf.expire()
            self?.updatePanel()
        }
        undoExpiry = end
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: end)
        refreshCards(announce: false)
    }

    private func restore(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        shelf.restore(ids)
        if shelf.recent.isEmpty { undoExpiry?.cancel() }
        inHistory = false
        if let id = ids.last, allRecords.contains(where: { $0.id == id && $0.phase.finished }) {
            state.detailID = id
        }
        refreshCards(announce: false)
    }

    private func toggleHistory() {
        inHistory.toggle()
        showingPositions = false
        state.expanded = true
        stopPrompt = nil
        updatePanel()
    }

    private func askToStop(_ row: TaskRecord) {
        stopPrompt = StopPrompt(title: "停止跟踪", message: "在 " + row.source + " 原会话中停止任务。右滑隐藏只收起这张卡片。")
        showingPositions = false
        updatePanel()
    }

    private func cancelExpiry() {
        expiry?.cancel()
        expiry = nil
    }

    private func presentNextNotice() {
        guard state.notice == nil, !pending.isEmpty else { return }
        let alert = pending.removeFirst()
        state.notice = alert
        let next = DispatchWorkItem { [weak self] in self?.dismissNotice() }
        expiry = next
        DispatchQueue.main.asyncAfter(deadline: .now() + (alert.phase.needsAttention ? 10 : 6), execute: next)
    }

    private func dismissNotice() {
        cancelExpiry()
        state.notice = nil
        presentNextNotice()
        updatePanel()
        log.notice("Banner dismissed, visible=\(self.panel.isVisible, privacy: .public)")
    }

    private func openNotice() {
        inHistory = false
        stopPrompt = nil
        state.detailID = state.notice?.id
        state.expanded = true
        dismissNotice()
    }

    private func updateMenu() {
        guard let button = status.button else { return }
        let attention = state.overview?.active.contains { $0.phase.needsAttention } ?? false
        let icon = offline ? "arrow.clockwise.circle" : attention ? "exclamationmark.circle.fill" : "list.bullet.indent"
        button.image = NSImage(systemSymbolName: icon, accessibilityDescription: "任务时间线")
        button.title = " " + (offline ? "重连中" : state.overview?.statusText ?? "…")
        button.toolTip = offline ? "正在重新连接本机任务时间线" : "任务时间线 · 点击展开或收起，右键查看选项"
        button.setAccessibilityLabel("任务时间线" + button.title)
    }

    @objc private func pressed() {
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            let menu = NSMenu()
            let label = state.expanded ? "收起任务时间线" : "展开任务时间线"
            menu.addItem(withTitle: label, action: #selector(toggle), keyEquivalent: "").target = self
            menu.addItem(withTitle: "移动浮窗…", action: #selector(showPositionPicker), keyEquivalent: "").target = self
            if !shelf.hidden.isEmpty {
                menu.addItem(withTitle: "隐藏与归档", action: #selector(openHistory), keyEquivalent: "").target = self
            }
            menu.addItem(.separator())
            menu.addItem(withTitle: "退出任务时间线", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
            status.menu = menu
            status.button?.performClick(nil)
            status.menu = nil
            return
        }
        toggle()
    }

    @objc func toggle() {
        showingPositions = false
        stopPrompt = nil
        inHistory = false
        state.expanded.toggle()
        if !state.expanded { state.detailID = nil }
        updatePanel()
    }

    @objc private func openHistory() {
        inHistory = false
        toggleHistory()
    }

    private var destination: NSScreen? {
        if let placement, let screen = NSScreen.screens.first(where: { $0.timelineID == placement.display }) {
            return screen
        }
        return status.button?.window?.screen ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func remember(_ position: PanelPlacement) {
        placement = position
        if let data = try? JSONEncoder().encode(position) {
            UserDefaults.standard.set(data, forKey: positionKey)
        }
    }

    private func moving(_ started: Bool) {
        if started {
            dragStart = panel.frame.origin
            log.debug("Title drag started")
            return
        }
        guard let original = dragStart else { return }
        dragStart = nil
        if panel.frame.origin != original, let screen = panel.screen {
            remember(PanelPlacement(display: screen.timelineID, panel: panel.frame, visible: screen.panelBounds))
            log.notice("Saved dragged panel position")
        }
        updatePanel()
    }

    private func displayChoices(active: NSScreen) -> [PanelChoice] {
        NSScreen.screens.enumerated().map { index, screen in
            let position = PanelPlacement(display: screen.timelineID,
                                          horizontal: placement?.horizontal ?? 1,
                                          top: placement?.top ?? 0)
            return PanelChoice(name: "显示器 \(index + 1) · \(screen.localizedName)", position: position, selected: active == screen)
        }
    }

    @objc private func showPositionPicker() {
        state.expanded = true
        showingPositions = true
        updatePanel()
    }

    private func movePanel(_ position: PanelPlacement) {
        showingPositions = false
        remember(position)
        updatePanel()
    }

    private func updatePanel() {
        if sliding { pendingRedraw = true; return }
        pendingRedraw = false
        guard dragStart == nil else { return }
        if !state.expanded { showingPositions = false }
        guard state.expanded || state.notice != nil else {
            panel.orderOut(nil)
            panel.contentView = nil
            return
        }
        guard let screen = destination else { return }
        let visible = screen.panelBounds
        let corners: [PanelChoice] = showingPositions ? [
            PanelChoice(name: "左上角", position: PanelPlacement(display: screen.timelineID, horizontal: 0), selected: false),
            PanelChoice(name: "右上角", position: PanelPlacement(display: screen.timelineID), selected: false)
        ] : []
        let displays = showingPositions ? displayChoices(active: screen) : []
        let pickerHeight = showingPositions ? CGFloat(65 + displays.count * 33) : 0
        let hidden = allRecords.filter { shelf.hidden.contains($0.id) }.sorted { $0.updated > $1.updated }
        if hidden.isEmpty { inHistory = false }
        let undo = shelf.label(for: allRecords)
        let reserve: CGFloat = (state.notice == nil ? 68 : 240) + pickerHeight
            + (undo == nil ? 0 : 48) + (stopPrompt == nil ? 0 : 146)
        let actions = CardActions(dragging: { [weak self] in self?.changeSwipe($0) },
                                  hide: { [weak self] in self?.hide($0) },
                                  stop: { [weak self] in self?.askToStop($0) },
                                  restore: { [weak self] in self?.restore([$0]) },
                                  undo: { [weak self] in
                                      guard let self else { return }
                                      self.restore(self.shelf.recent)
                                  },
                                  history: { [weak self] in self?.toggleHistory() })
        let content = Board(viewState: state, offline: offline,
                            maxHeight: min(580, max(110, visible.height - reserve)),
                            close: { [weak self] in self?.toggle() },
                            toggleDetail: { [weak self] id in
                                guard let self else { return }
                                self.state.detailID = self.state.detailID == id ? nil : id
                                self.updatePanel()
                            },
                            openNotice: { [weak self] in self?.openNotice() },
                            dismissNotice: { [weak self] in self?.dismissNotice() },
                            moving: { [weak self] started in self?.moving(started) },
                            showPositions: { [weak self] in
                                self?.showingPositions.toggle()
                                self?.updatePanel()
                            },
                            corners: corners, displays: displays,
                            choosePosition: { [weak self] position in self?.movePanel(position) },
                            hidden: hidden, inHistory: inHistory, undoText: undo, stopPrompt: stopPrompt,
                            actions: actions, answerStop: { [weak self] in self?.stopPrompt = nil; self?.updatePanel() })
        let host: BoardHost
        if let current = panel.contentView as? BoardHost {
            current.rootView = content
            current.layoutSubtreeIfNeeded()
            host = current
        } else {
            host = BoardHost(rootView: content)
            host.sizingOptions = [.intrinsicContentSize]
            panel.contentView = host
        }
        let size = host.fittingSize
        let position = placement ?? PanelPlacement(display: screen.timelineID)
        let frame = position.frame(size: size, in: visible)
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
        panel.orderFrontRegardless()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        updatePanel()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        state.expanded = true
        updatePanel()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        undoExpiry?.cancel()
        poller?.cancel()
        cancelExpiry()
        NSStatusBar.system.removeStatusItem(status)
    }
}
