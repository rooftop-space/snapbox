import Cocoa
import Carbon.HIToolbox
import ServiceManagement

// MARK: - 동작 목록

enum Action: UInt32, CaseIterable {
    case leftHalf = 1, rightHalf, topHalf, bottomHalf
    case topLeft, topRight, bottomLeft, bottomRight
    case leftThird, centerThird, rightThird, leftTwoThirds, rightTwoThirds
    case maximize, center, restore
    case nextDisplay, prevDisplay

    var title: String {
        switch self {
        case .leftHalf: return "왼쪽 절반"
        case .rightHalf: return "오른쪽 절반"
        case .topHalf: return "위쪽 절반"
        case .bottomHalf: return "아래쪽 절반"
        case .topLeft: return "왼쪽 위"
        case .topRight: return "오른쪽 위"
        case .bottomLeft: return "왼쪽 아래"
        case .bottomRight: return "오른쪽 아래"
        case .leftThird: return "왼쪽 1/3"
        case .centerThird: return "가운데 1/3"
        case .rightThird: return "오른쪽 1/3"
        case .leftTwoThirds: return "왼쪽 2/3"
        case .rightTwoThirds: return "오른쪽 2/3"
        case .maximize: return "최대화"
        case .center: return "가운데로"
        case .restore: return "원래 크기로"
        case .nextDisplay: return "다음 모니터로"
        case .prevDisplay: return "이전 모니터로"
        }
    }

    /// 단축키 (가상 키 코드, 메뉴에 보일 글자)
    var key: (code: Int, menu: String) {
        func fn(_ c: Int) -> String { String(UnicodeScalar(UInt16(c))!) }
        switch self {
        case .leftHalf, .prevDisplay: return (kVK_LeftArrow, fn(NSLeftArrowFunctionKey))
        case .rightHalf, .nextDisplay: return (kVK_RightArrow, fn(NSRightArrowFunctionKey))
        case .topHalf: return (kVK_UpArrow, fn(NSUpArrowFunctionKey))
        case .bottomHalf: return (kVK_DownArrow, fn(NSDownArrowFunctionKey))
        case .topLeft: return (kVK_ANSI_U, "u")
        case .topRight: return (kVK_ANSI_I, "i")
        case .bottomLeft: return (kVK_ANSI_J, "j")
        case .bottomRight: return (kVK_ANSI_K, "k")
        case .leftThird: return (kVK_ANSI_D, "d")
        case .centerThird: return (kVK_ANSI_F, "f")
        case .rightThird: return (kVK_ANSI_G, "g")
        case .leftTwoThirds: return (kVK_ANSI_E, "e")
        case .rightTwoThirds: return (kVK_ANSI_T, "t")
        case .maximize: return (kVK_Return, "\r")
        case .center: return (kVK_ANSI_C, "c")
        case .restore: return (kVK_Delete, "\u{8}")
        }
    }

    /// 기본은 ⌃⌥, 모니터 이동만 ⌃⌥⌘
    var usesCommand: Bool { self == .nextDisplay || self == .prevDisplay }

    /// 화면 안에서 차지할 자리 (0~1 비율, y는 위에서부터)
    var unitRect: CGRect? {
        let t = 1.0 / 3.0
        switch self {
        case .leftHalf: return CGRect(x: 0, y: 0, width: 0.5, height: 1)
        case .rightHalf: return CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        case .topHalf: return CGRect(x: 0, y: 0, width: 1, height: 0.5)
        case .bottomHalf: return CGRect(x: 0, y: 0.5, width: 1, height: 0.5)
        case .topLeft: return CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
        case .topRight: return CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
        case .bottomLeft: return CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)
        case .bottomRight: return CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        case .leftThird: return CGRect(x: 0, y: 0, width: t, height: 1)
        case .centerThird: return CGRect(x: t, y: 0, width: t, height: 1)
        case .rightThird: return CGRect(x: 2 * t, y: 0, width: t, height: 1)
        case .leftTwoThirds: return CGRect(x: 0, y: 0, width: 2 * t, height: 1)
        case .rightTwoThirds: return CGRect(x: t, y: 0, width: 2 * t, height: 1)
        case .maximize: return CGRect(x: 0, y: 0, width: 1, height: 1)
        default: return nil
        }
    }
}

// MARK: - 창 다루기 (손쉬운 사용 API)

func near(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 12) -> Bool {
    abs(a.minX - b.minX) < tolerance && abs(a.minY - b.minY) < tolerance
        && abs(a.width - b.width) < tolerance && abs(a.height - b.height) < tolerance
}

final class WindowMover {
    private struct Memory {
        let window: AXUIElement
        var original: CGRect
        var lastSet: CGRect
    }
    private var memories: [Memory] = []

    /// 메뉴 막대·독을 뺀 화면 영역들. 손쉬운 사용 좌표(주 모니터 왼쪽 위가 원점)로 바꿔서 준다.
    private func screenAreas() -> [CGRect] {
        guard let primary = NSScreen.screens.first else { return [] }
        let h = primary.frame.height
        return NSScreen.screens.map { s in
            let v = s.visibleFrame
            return CGRect(x: v.minX, y: h - v.maxY, width: v.width, height: v.height)
        }
    }

    private func focusedWindow() -> AXUIElement? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let v = value, CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    private func frame(of window: AXUIElement) -> CGRect? {
        var p: CFTypeRef?, s: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &p) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &s) == .success
        else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &point)
        AXValueGetValue(s as! AXValue, .cgSize, &size)
        return CGRect(origin: point, size: size)
    }

    private func setFrame(_ rect: CGRect, of window: AXUIElement) {
        var origin = rect.origin, size = rect.size
        guard let p = AXValueCreate(.cgPoint, &origin), let s = AXValueCreate(.cgSize, &size) else { return }
        // 크기 → 위치 → 크기 순서. 모니터를 넘어갈 때 크기가 잘리는 일을 막는다.
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, s)
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, p)
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, s)
    }

    private func areaIndex(for frame: CGRect, in areas: [CGRect]) -> Int {
        var best = 0
        var bestSize: CGFloat = -1
        for (i, a) in areas.enumerated() {
            let r = a.intersection(frame)
            let size = r.isNull ? 0 : r.width * r.height
            if size > bestSize { best = i; bestSize = size }
        }
        return best
    }

    private func place(_ unit: CGRect, in area: CGRect) -> CGRect {
        CGRect(x: (area.minX + unit.minX * area.width).rounded(),
               y: (area.minY + unit.minY * area.height).rounded(),
               width: (unit.width * area.width).rounded(),
               height: (unit.height * area.height).rounded())
    }

    /// 성공하면 true
    @discardableResult
    func perform(_ action: Action) -> Bool {
        guard let window = focusedWindow(), let current = frame(of: window) else { return false }
        let areas = screenAreas()
        guard !areas.isEmpty else { return false }
        let index = areaIndex(for: current, in: areas)
        let area = areas[index]
        let memoryIndex = memories.firstIndex { CFEqual($0.window, window) }

        if action == .restore {
            guard let i = memoryIndex else { return false }
            setFrame(memories[i].original, of: window)
            memories.remove(at: i)
            return true
        }

        var target: CGRect
        switch action {
        case .center:
            let w = min(current.width, area.width), h = min(current.height, area.height)
            target = CGRect(x: (area.midX - w / 2).rounded(), y: (area.midY - h / 2).rounded(), width: w, height: h)
        case .nextDisplay, .prevDisplay:
            guard areas.count > 1 else { return false }
            let step = action == .nextDisplay ? 1 : areas.count - 1
            let dest = areas[(index + step) % areas.count]
            // 지금 화면에서의 비율 그대로 옮긴다
            let unit = CGRect(x: (current.minX - area.minX) / area.width,
                              y: (current.minY - area.minY) / area.height,
                              width: min(current.width / area.width, 1),
                              height: min(current.height / area.height, 1))
            target = place(unit, in: dest)
        default:
            guard var unit = action.unitRect else { return false }
            // 좌우 절반은 같은 키를 또 누르면 1/2 → 2/3 → 1/3 로 돈다
            if action == .leftHalf || action == .rightHalf {
                let widths: [CGFloat] = [0.5, 2.0 / 3.0, 1.0 / 3.0]
                func rect(_ w: CGFloat) -> CGRect {
                    CGRect(x: action == .leftHalf ? 0 : 1 - w, y: 0, width: w, height: 1)
                }
                if let i = widths.firstIndex(where: { near(current, place(rect($0), in: area)) }) {
                    unit = rect(widths[(i + 1) % widths.count])
                }
            }
            target = place(unit, in: area)
        }

        remember(window, from: current, to: target)
        setFrame(target, of: window)
        return true
    }

    /// 원래 자리를 기억해 둔다 (사용자가 손으로 옮긴 뒤라면 새로 기억)
    private func remember(_ window: AXUIElement, from current: CGRect, to target: CGRect) {
        if let i = memories.firstIndex(where: { CFEqual($0.window, window) }) {
            if !near(current, memories[i].lastSet) { memories[i].original = current }
            memories[i].lastSet = target
        } else {
            memories.append(Memory(window: window, original: current, lastSet: target))
            if memories.count > 50 { memories.removeFirst() }
        }
    }

    // MARK: 끌어다 붙이기용

    /// 마우스 아래에 있는 창과 그 자리
    func windowUnderMouse() -> (AXUIElement, CGRect)? {
        guard let primary = NSScreen.screens.first else { return nil }
        let m = NSEvent.mouseLocation
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.2) // 멈춘 앱 때문에 오래 기다리지 않게
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(m.x), Float(primary.frame.height - m.y), &hit) == .success,
              let element = hit else { return nil }
        var window = element
        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
        if (role as? String) != (kAXWindowRole as String) {
            var w: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXWindowAttribute as CFString, &w) == .success,
                  let v = w, CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
            window = v as! AXUIElement
        }
        guard let f = frame(of: window) else { return nil }
        return (window, f)
    }

    func currentFrame(of window: AXUIElement) -> CGRect? { frame(of: window) }

    /// screen 번째 모니터에서 action 이 차지할 자리 (손쉬운 사용 좌표)
    func targetRect(for action: Action, screen: Int) -> CGRect? {
        let areas = screenAreas()
        guard areas.indices.contains(screen), let unit = action.unitRect else { return nil }
        return place(unit, in: areas[screen])
    }

    /// 이 창이 Snapbox 로 붙여 둔 그 자리에 그대로 있으면, 붙이기 전 자리를 준다
    func originalFrame(ofSnapped window: AXUIElement, at frame: CGRect) -> CGRect? {
        guard let i = memories.firstIndex(where: { CFEqual($0.window, window) }),
              near(frame, memories[i].lastSet) else { return nil }
        return memories[i].original
    }

    /// 끌어낸 창을 원래 크기로 되돌리고, 붙였던 기억은 지운다
    func unsnap(_ window: AXUIElement, to frame: CGRect) {
        memories.removeAll { CFEqual($0.window, window) }
        setFrame(frame, of: window)
    }

    func snap(_ window: AXUIElement, from original: CGRect, to target: CGRect) {
        remember(window, from: original, to: target)
        setFrame(target, of: window)
    }
}

// MARK: - 끌어다 붙이기

final class DragSnapper {
    private let mover: WindowMover
    private var monitor: Any?
    private var window: AXUIElement?
    private var startFrame = CGRect.zero
    private var looked = false   // 이번 끌기에서 창을 찾아봤는지
    private var moving = false   // 창이 실제로 옮겨지고 있는지
    private var zone: (action: Action, screen: Int)?
    private var unsnapSize: CGSize?  // 붙어 있던 창이면, 끌어낼 때 돌아갈 원래 크기
    private var target = CGRect.zero
    private var overlay: NSWindow?

    private let edge: CGFloat = 4      // 가장자리로 치는 두께
    private let corner: CGFloat = 120  // 모서리로 치는 길이

    init(mover: WindowMover) { self.mover = mover }

    var isOn: Bool { monitor != nil }

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) {
            [weak self] event in self?.handle(event)
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        reset()
    }

    private func reset() {
        hideOverlay()
        window = nil
        looked = false
        moving = false
        zone = nil
        unsnapSize = nil
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            reset()
        case .leftMouseDragged:
            dragged()
        case .leftMouseUp:
            if let window, zone != nil {
                let (from, to) = (startFrame, target)
                // 앱이 끌기를 끝낸 다음에 옮긴다
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [mover] in
                    mover.snap(window, from: from, to: to)
                }
            }
            reset()
        default:
            break
        }
    }

    private func dragged() {
        if !looked {
            looked = true
            if let (w, f) = mover.windowUnderMouse() {
                window = w
                startFrame = f
                unsnapSize = mover.originalFrame(ofSnapped: w, at: f)?.size
            }
        }
        guard let window else { return }
        if let size = unsnapSize { restoreSize(window, to: size) }

        guard let new = zoneUnderMouse() else {
            if zone != nil { zone = nil; hideOverlay() }
            return
        }
        if let zone, zone.action == new.action, zone.screen == new.screen { return }

        if !moving {
            // 위치만 바뀌고 크기는 그대로일 때만 "창을 끄는 중"으로 본다 (글자 선택·크기 조절 제외)
            guard let now = mover.currentFrame(of: window),
                  abs(now.width - startFrame.width) < 2, abs(now.height - startFrame.height) < 2,
                  abs(now.minX - startFrame.minX) > 2 || abs(now.minY - startFrame.minY) > 2
            else { return }
            moving = true
        }
        guard let rect = mover.targetRect(for: new.action, screen: new.screen) else { return }
        zone = new
        target = rect
        showOverlay(rect)
    }

    /// 붙어 있던 창을 끌어내기 시작하면 원래 크기로 되돌린다
    private func restoreSize(_ window: AXUIElement, to size: CGSize) {
        guard let now = mover.currentFrame(of: window) else { unsnapSize = nil; return }
        // 크기가 바뀌었으면 끌기가 아니라 크기 조절이다
        guard abs(now.width - startFrame.width) < 2, abs(now.height - startFrame.height) < 2 else {
            unsnapSize = nil
            return
        }
        // 조금이라도 끌려 나올 때까지 기다린다
        guard abs(now.minX - startFrame.minX) > 6 || abs(now.minY - startFrame.minY) > 6 else { return }
        unsnapSize = nil

        // 마우스가 창 안에서 같은 비율 자리에 오도록 가로 위치를 맞춘다
        let mouseX = NSEvent.mouseLocation.x
        let ratio = now.width > 0 ? min(max((mouseX - now.minX) / now.width, 0), 1) : 0.5
        let restored = CGRect(x: (mouseX - ratio * size.width).rounded(), y: now.minY,
                              width: size.width, height: size.height)
        mover.unsnap(window, to: restored)
        startFrame = restored
        moving = true
    }

    private func zoneUnderMouse() -> (action: Action, screen: Int)? {
        let m = NSEvent.mouseLocation
        guard let index = NSScreen.screens.firstIndex(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(m) })
        else { return nil }
        let f = NSScreen.screens[index].frame
        let left = m.x <= f.minX + edge, right = m.x >= f.maxX - edge - 1
        let top = m.y >= f.maxY - edge - 1, bottom = m.y <= f.minY + edge
        let nearLeft = m.x <= f.minX + corner, nearRight = m.x >= f.maxX - corner
        let nearTop = m.y >= f.maxY - corner, nearBottom = m.y <= f.minY + corner

        let action: Action
        if left || right {
            if nearTop { action = left ? .topLeft : .topRight }
            else if nearBottom { action = left ? .bottomLeft : .bottomRight }
            else { action = left ? .leftHalf : .rightHalf }
        } else if top {
            action = nearLeft ? .topLeft : nearRight ? .topRight : .maximize
        } else if bottom {
            if nearLeft { action = .bottomLeft }
            else if nearRight { action = .bottomRight }
            else {
                let t = (m.x - f.minX) / f.width
                action = t < 1.0 / 3.0 ? .leftThird : t < 2.0 / 3.0 ? .centerThird : .rightThird
            }
        } else {
            return nil
        }
        return (action, index)
    }

    // 붙을 자리를 미리 보여 주는 반투명 상자
    private func showOverlay(_ axRect: CGRect) {
        guard let primary = NSScreen.screens.first else { return }
        let rect = CGRect(x: axRect.minX, y: primary.frame.height - axRect.maxY,
                          width: axRect.width, height: axRect.height).insetBy(dx: 6, dy: 6)
        if overlay == nil {
            let w = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.ignoresMouseEvents = true
            w.level = .floating
            w.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
            let view = NSView()
            view.wantsLayer = true
            view.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
            view.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.85).cgColor
            view.layer?.borderWidth = 2
            view.layer?.cornerRadius = 12
            w.contentView = view
            overlay = w
        }
        overlay?.setFrame(rect, display: true)
        overlay?.orderFrontRegardless()
    }

    private func hideOverlay() {
        overlay?.orderOut(nil)
        overlay = nil // 안 쓸 때는 메모리에서 내린다
    }
}

// MARK: - 전역 단축키 (Carbon)

final class HotKeys {
    static var handler: ((Action) -> Void)?
    private var refs: [EventHotKeyRef] = []

    func register() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            if let action = Action(rawValue: id.id) { HotKeys.handler?(action) }
            return noErr
        }, 1, &spec, nil, nil)

        for action in Action.allCases {
            var mods = UInt32(controlKey | optionKey)
            if action.usesCommand { mods |= UInt32(cmdKey) }
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: OSType(0x534E_4150), id: action.rawValue) // 'SNAP'
            let status = RegisterEventHotKey(UInt32(action.key.code), mods, id, GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref { refs.append(ref) } else {
                NSLog("단축키 등록 실패: \(action.title) (\(status))")
            }
        }
    }
}

// MARK: - 앱

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let mover = WindowMover()
    private let hotKeys = HotKeys()
    private lazy var dragSnapper = DragSnapper(mover: mover)
    private var dragItem: NSMenuItem?
    private var permissionItem: NSMenuItem?
    private var loginItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: "Snapbox")
        let menu = NSMenu()
        menu.delegate = self
        fill(menu)
        statusItem.menu = menu

        HotKeys.handler = { [weak self] action in self?.run(action) }
        hotKeys.register()
        UserDefaults.standard.register(defaults: ["dragSnap": true])
        if UserDefaults.standard.bool(forKey: "dragSnap") { dragSnapper.start() }
        askPermissionIfNeeded(prompt: true)
    }

    func menuWillOpen(_ menu: NSMenu) {
        permissionItem?.isHidden = AXIsProcessTrusted()
        loginItem?.state = SMAppService.mainApp.status == .enabled ? .on : .off
        dragItem?.state = dragSnapper.isOn ? .on : .off
    }

    private func fill(_ menu: NSMenu) {
        let permission = NSMenuItem(title: "⚠️ 손쉬운 사용 권한 켜기…", action: #selector(openPermissionSettings), keyEquivalent: "")
        permission.target = self
        menu.addItem(permission)
        permissionItem = permission
        menu.addItem(.separator())

        let groups: [[Action]] = [
            [.leftHalf, .rightHalf, .topHalf, .bottomHalf],
            [.topLeft, .topRight, .bottomLeft, .bottomRight],
            [.leftThird, .centerThird, .rightThird, .leftTwoThirds, .rightTwoThirds],
            [.maximize, .center, .restore],
            [.nextDisplay, .prevDisplay],
        ]
        for group in groups {
            for action in group {
                let item = NSMenuItem(title: action.title, action: #selector(menuAction(_:)), keyEquivalent: action.key.menu)
                item.keyEquivalentModifierMask = action.usesCommand ? [.control, .option, .command] : [.control, .option]
                item.tag = Int(action.rawValue)
                item.target = self
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }

        let drag = NSMenuItem(title: "끌어다 붙이기", action: #selector(toggleDrag), keyEquivalent: "")
        drag.target = self
        menu.addItem(drag)
        dragItem = drag
        let login = NSMenuItem(title: "로그인할 때 자동 실행", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        menu.addItem(login)
        loginItem = login
        let about = NSMenuItem(title: "Snapbox 정보", action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        menu.addItem(about)
        menu.addItem(NSMenuItem(title: "Snapbox 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc private func menuAction(_ sender: NSMenuItem) {
        guard let action = Action(rawValue: UInt32(sender.tag)) else { return }
        // 메뉴가 닫히고 원래 앱이 다시 앞에 온 뒤에 실행
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.run(action) }
    }

    private func run(_ action: Action) {
        // 권한 창은 켤 때 한 번만 띄운다. 그 뒤로는 소리만 낸다 (메뉴의 "권한 켜기"로 설정을 연다).
        guard askPermissionIfNeeded(prompt: false) else { NSSound.beep(); return }
        if !mover.perform(action) { NSSound.beep() }
    }

    @discardableResult
    private func askPermissionIfNeeded(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    @objc private func openPermissionSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    @objc private func toggleDrag() {
        if dragSnapper.isOn { dragSnapper.stop() } else { dragSnapper.start() }
        UserDefaults.standard.set(dragSnapper.isOn, forKey: "dragSnap")
    }

    /// 아이콘·이름·버전·저작권이 나오는 기본 정보 창 (내용은 Info.plist 에서 읽는다)
    @objc private func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(nil)
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSLog("자동 실행 설정 실패: \(error.localizedDescription)")
            NSSound.beep()
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
