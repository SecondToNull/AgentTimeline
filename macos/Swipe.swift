import SwiftUI
import AppKit

// Select the property wrapper when building with the macOS command-line SDK.
typealias ViewState<Value> = SwiftUI.State<Value>

struct SwipeMotion {
    enum Release { case close, reveal, hide }
    static let menu: CGFloat = 142
    static let single: CGFloat = 76
    static func threshold(_ width: CGFloat) -> CGFloat { width * 0.60 }

    static func horizontalDelta(x: CGFloat, y: CGFloat, natural: Bool, tracking: Bool) -> CGFloat? {
        guard tracking || (abs(x) > abs(y) * 1.25 && abs(x) > 0.5) else { return nil }
        return natural ? x : -x
    }

    static func outcome(distance: CGFloat, width: CGFloat, speed: CGFloat, wasOpen: Bool) -> Release {
        if speed < -360 || distance < 38 { return .close }
        let fling = speed > 870 && distance > width * 0.24 && !wasOpen
        if distance >= threshold(width) || fling { return .hide }
        return .reveal
    }

    static func offset(_ raw: CGFloat, width: CGFloat) -> CGFloat {
        let edge = width * 0.66
        if raw < 0 { return 0 }
        return raw <= edge ? raw : min(width, edge + (raw - edge) * 0.29)
    }
}

private struct SwipeInput: NSViewRepresentable {
    var start: () -> CGFloat
    var change: (CGFloat, CGFloat) -> Void
    var finish: (SwipeMotion.Release, CGFloat) -> Void
    var tap: () -> Void

    final class Surface: NSView {
        var input: SwipeInput?
        private var origin: CGPoint?
        private var vertical = false
        private var base: CGFloat?
        private var movement: CGFloat = 0
        private var samples: [(TimeInterval, CGFloat)] = []
        private var wheelEnd: DispatchWorkItem?
        private var wheeling = false
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        private func begin(_ event: NSEvent) {
            let start = input?.start() ?? 0
            base = start
            movement = 0
            samples = [(event.timestamp, 0)]
        }

        private func update(_ event: NSEvent, _ distance: CGFloat) {
            guard let base else { return }
            movement = distance
            samples.append((event.timestamp, distance))
            while samples.count > 2 && event.timestamp - samples[0].0 > 0.11 { samples.removeFirst() }
            input?.change(SwipeMotion.offset(base + movement, width: bounds.width), bounds.width)
        }

        private func finish(_ time: TimeInterval, cancelled: Bool = false) {
            guard let base, let first = samples.first, let last = samples.last else { return }
            self.base = nil
            wheelEnd?.cancel()
            wheelEnd = nil
            wheeling = false
            let velocity = time - last.0 > 0.09 ? 0 : (last.1 - first.1) / max(0.04, time - first.0)
            let outcome = SwipeMotion.outcome(distance: base + movement, width: bounds.width,
                                              speed: velocity, wasOpen: base > 0)
            input?.finish(cancelled ? .close : outcome, max(0, velocity))
        }

        override func mouseDown(with event: NSEvent) {
            guard !wheeling else { return }
            vertical = false
            origin = event.locationInWindow
        }
        override func mouseDragged(with event: NSEvent) {
            guard let origin, !vertical else { return }
            let dx = event.locationInWindow.x - origin.x
            let dy = event.locationInWindow.y - origin.y
            if base == nil {
                guard max(abs(dx),abs(dy)) >= 6 else { return }
                if abs(dx) <= abs(dy) { vertical = true; return }
                begin(event)
            }
            update(event, dx)
        }
        override func mouseUp(with event: NSEvent) {
            guard origin != nil else { return }
            origin = nil
            if base != nil { finish(event.timestamp) }
            else if !vertical { input?.tap() }
        }

        override func scrollWheel(with event: NSEvent) {
            if origin != nil { return }
            if !event.momentumPhase.isEmpty {
                if abs(event.scrollingDeltaX) < abs(event.scrollingDeltaY) { super.scrollWheel(with: event) }
                return
            }
            guard let dx = SwipeMotion.horizontalDelta(x: event.scrollingDeltaX, y: event.scrollingDeltaY,
                                                       natural: event.isDirectionInvertedFromDevice, tracking: wheeling) else {
                super.scrollWheel(with: event)
                return
            }
            if !wheeling {
                begin(event)
                wheeling = true
            }
            if dx != 0 { update(event, movement + dx) }
            wheelEnd?.cancel()
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                finish(event.timestamp, cancelled: event.phase.contains(.cancelled))
            } else {
                let time = event.timestamp
                let end = DispatchWorkItem { [weak self] in self?.finish(time) }
                wheelEnd = end
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.13, execute: end)
            }
        }
    }
    func makeNSView(context: Context) -> Surface {
        let view = Surface()
        view.toolTip = "点击展开，向右拖动查看操作"
        return view
    }
    func updateNSView(_ view: Surface, context: Context) { view.input = self }
}

struct CardActions {
    var dragging: (Bool) -> Void = { _ in }
    var hide: (TaskRecord) -> Void = { _ in }
    var stop: (TaskRecord) -> Void = { _ in }
    var restore: (String) -> Void = { _ in }
    var undo: () -> Void = {}
    var history: () -> Void = {}
}

struct SwipeCard: View {
    let record: TaskRecord
    let detailed: Bool
    let hasBanner: Bool
    let actions: CardActions
    let toggle: () -> Void
    @Binding var opened: String?
    @ViewState private var x: CGFloat = 0
    @ViewState private var width: CGFloat = 332
    @ViewState private var leaving = false
    @ViewState private var collapsed = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    private var menu: CGFloat { record.phase.finished ? SwipeMotion.single : SwipeMotion.menu }
    private var primary: String { record.phase.finished ? "归档" : "隐藏" }
    private var icon: String { record.phase.finished ? "archivebox.fill" : "eye.slash.fill" }
    private var armed: Bool { x >= SwipeMotion.threshold(width) }
    private var spring: Animation? { reduce ? nil : .spring(response: 0.31, dampingFraction: 0.82) }

    private func settle(_ reveal: Bool) {
        opened = reveal ? record.id : nil
        withAnimation(spring) { x = reveal ? menu : 0 }
    }

    private func remove(_ speed: CGFloat = 0) {
        guard !leaving else { return }
        leaving = true
        actions.dragging(true)
        opened = nil
        let duration = reduce ? 0.0 : min(0.245, max(0.14, 0.25 - Double(speed) / 14500))
        withAnimation(.timingCurve(0.15, 0.65, 0.36, 1, duration: duration)) { x = width + 18 }
        withAnimation(.easeInOut(duration: duration * 0.8).delay(duration * 0.38)) { collapsed = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration * 1.18) {
            actions.hide(record)
            actions.dragging(false)
        }
    }

    private func stop() {
        settle(false)
        actions.stop(record)
    }

    private func control(_ label: String, _ symbol: String, _ color: Color,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 16, weight: .medium))
                Text(label).font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(color)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label + "「" + record.title + "」")
    }

    @ViewBuilder private var tray: some View {
        if x > 0 {
            if armed || leaving {
                HStack(spacing: 9) {
                    Image(systemName: leaving ? "checkmark" : icon).font(.system(size: 17, weight: .semibold))
                    Text(leaving ? "已" + primary : "松手" + primary).font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(.white).padding(.leading, 22)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(Color.indigo)
                .opacity(collapsed ? 0 : 1)
            } else {
                HStack(spacing: 0) {
                    control(primary, icon, .indigo) { remove() }
                    if !record.phase.finished {
                        control("停止说明", "info.circle", Color(red: 0.83, green: 0.23, blue: 0.23), action: stop)
                    }
                }
                .frame(width: menu)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(record.phase.finished ? Color.indigo : Color(red: 0.83, green: 0.23, blue: 0.23))
            }
        }
    }

    var body: some View {
        TaskCard(record: record, detailed: detailed, hasBanner: hasBanner, toggle: toggle)
            .overlay {
                SwipeInput(start: {
                    let start = x
                    actions.dragging(true)
                    opened = record.id
                    return start
                }, change: { offset, span in
                    x = offset
                    width = span
                }, finish: { result, speed in
                    if result == .hide { remove(speed) }
                    else {
                        settle(result == .reveal)
                        actions.dragging(false)
                    }
                }, tap: {
                    if opened != nil { settle(false) } else { toggle() }
                })
            }
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 13))
            .offset(x: x)
            .background(alignment: .leading) { tray }
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .allowsHitTesting(!leaving)
            .frame(height: collapsed ? 0 : nil, alignment: .top)
            .clipped()
            .onChange(of: opened) { _, id in
                if id != record.id && !leaving { withAnimation(spring) { x = 0 } }
            }
            .accessibilityAction(named: Text(primary)) { remove() }
    }
}
