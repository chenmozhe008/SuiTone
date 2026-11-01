import AppKit

/// 验收用：往自己的窗口里注入真实的鼠标拖动，用来验证「裁切框到底能不能拖」。
///
/// 走的是 `NSApp.sendEvent`，和真手按下去走的是同一条路（命中测试 → SwiftUI 手势），
/// 所以能验证手势本身通不通；而用 CGEvent 往外发事件需要系统的辅助功能授权，常常发不出去。
///
/// 用法：`-debugDrag "0.28,0.30,0.55,0.70"`，多个手势用 `;` 隔开，依次执行。
/// 四个数是窗口内容区的比例坐标（左上角为原点）：起点 x、起点 y、终点 x、终点 y。
/// 每一步都把框和当前页打回标准输出，配合启动日志看有没有生效。
enum DebugDrag {
    /// 命令行启动的 App 把 stdout 重定向到文件时是全缓冲的，不刷就看不到日志。
    private static func log(_ text: String) {
        print(text)
        fflush(stdout)
    }

    @MainActor
    static func run(_ spec: String, box: @escaping () -> [Double]?, tab: @escaping () -> String) async {
        // 窗口可能还没 order front，等一会儿再发事件。
        var window: NSWindow?
        for _ in 0..<40 {
            window = NSApp.windows
                .filter({ $0.isVisible && $0.contentView != nil })
                .max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })
            if window != nil { break }
            try? await Task.sleep(for: .milliseconds(250))
        }
        guard let window, let content = window.contentView else { log("debugDrag 找不到窗口"); return }

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .milliseconds(400))
        log("debugDrag 窗口 key=\(window.isKeyWindow) visible=\(window.isVisible) appActive=\(NSApp.isActive) frame=\(window.frame)")
        // 内容区是左下角原点，比例坐标是左上角原点，换算一下 y。
        let rect = content.frame
        func point(_ fx: Double, _ fy: Double) -> NSPoint {
            NSPoint(x: rect.minX + rect.width * fx, y: rect.maxY - rect.height * fy)
        }
        func event(_ type: NSEvent.EventType, _ location: NSPoint) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                               timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                               clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
        }

        for part in spec.split(separator: ";") {
            let values = part.split(separator: ",").compactMap { Double($0) }
            guard values.count == 4 else { log("debugDrag 每段应为 4 个数，跳过：\(part)"); continue }
            let start = point(values[0], values[1]), end = point(values[2], values[3])
            log("debugDrag 段 \(part) 框（拖动前）=\(String(describing: box())) 页=\(tab())")
            if let down = event(.leftMouseDown, start) { NSApp.sendEvent(down) }
            for step in 1...12 {
                let t = Double(step) / 12
                let location = NSPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
                if let drag = event(.leftMouseDragged, location) { NSApp.sendEvent(drag) }
            }
            if let up = event(.leftMouseUp, end) { NSApp.sendEvent(up) }
            log("debugDrag 段 \(part) 框（拖动后）=\(String(describing: box())) 页=\(tab())")
        }
    }
}

/// 验收用：往窗口里补一次真实点击（可以指定连击次数），验「单击只选中、双击才新建」这类规则。
/// 用法：`-debugClick "0.42,0.55;0.42,0.55@2"`——`@2` 表示双击。
enum DebugClick {
    private static func log(_ text: String) {
        print(text)
        fflush(stdout)
    }

    @MainActor
    static func run(_ spec: String, state: @escaping () -> String) async {
        guard let window = await DebugKey.mainWindow() else { log("debugClick 找不到窗口"); return }
        guard let content = window.contentView else { return }
        try? await Task.sleep(for: .milliseconds(500))
        let rect = content.frame
        func event(_ type: NSEvent.EventType, _ location: NSPoint, clicks: Int) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                               timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                               clickCount: clicks, pressure: type == .leftMouseUp ? 0 : 1)
        }

        for part in spec.split(separator: ";") {
            let pieces = part.split(separator: "@")
            let values = pieces.first?.split(separator: ",").compactMap { Double($0) } ?? []
            guard values.count == 2 else { log("debugClick 每段应为 x,y[@连击]，跳过：\(part)"); continue }
            let clicks = pieces.count > 1 ? (Int(pieces[1]) ?? 1) : 1
            let point = NSPoint(x: rect.minX + rect.width * values[0], y: rect.maxY - rect.height * values[1])
            log("debugClick \(part) 之前：\(state())")
            for count in 1...max(1, clicks) {
                if let down = event(.leftMouseDown, point, clicks: count) { NSApp.sendEvent(down) }
                // 一个 1 像素的拖动：SwiftUI 的手势要看到拖动事件才会走 onEnded，
                // 只发按下抬起的「干净点击」它是不认的。
                let nudged = NSPoint(x: point.x + 1, y: point.y)
                if let drag = event(.leftMouseDragged, nudged, clicks: count) { NSApp.sendEvent(drag) }
                if let up = event(.leftMouseUp, nudged, clicks: count) { NSApp.sendEvent(up) }
                try? await Task.sleep(for: .milliseconds(60))
            }
            // 分段间隔 250ms：比画布双击窗口（0.4s）短，两段同坐标就是一次真双击；
            // 比手势处理间隔长，两段的状态在日志里分得开。
            try? await Task.sleep(for: .milliseconds(250))
            log("debugClick \(part) 之后：\(state())")
        }
    }
}

/// 验收用：往窗口里补一个真实按键，验证「回车＝确定」这条路通不通。
/// 和真手一样走 `NSApp.sendEvent`，会先经过 local key monitor，所以能验证兜底逻辑。
enum DebugKey {
    private static func log(_ text: String) {
        print(text)
        fflush(stdout)
    }

    @MainActor
    static func pressReturn(box: @escaping () -> [Double]?, applied: @escaping () -> [Double]?, tab: @escaping () -> String) async {
        var window: NSWindow?
        for _ in 0..<40 {
            window = NSApp.windows
                .filter({ $0.isVisible && $0.contentView != nil })
                .max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })
            if window != nil { break }
            try? await Task.sleep(for: .milliseconds(250))
        }
        guard let window else { log("debugKey 找不到窗口"); return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .milliseconds(600))
        log("debugKey 回车前 页=\(tab()) 框=\(String(describing: box())) 已写入=\(String(describing: applied()))")
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil,
                                           characters: "\r", charactersIgnoringModifiers: "\r",
                                           isARepeat: false, keyCode: 36) else {
            log("debugKey 造不出回车事件"); return
        }
        NSApp.sendEvent(event)
        try? await Task.sleep(for: .milliseconds(800))
        log("debugKey 回车后 页=\(tab()) 框=\(String(describing: box())) 已写入=\(String(describing: applied()))")
    }

    /// 验收用：按一下方向键／删除键／Esc，看快捷键有没有接住。`-debugKey right`
    @MainActor
    static func press(_ name: String, state: @escaping () -> String) async {
        let keys: [String: (keyCode: UInt16, characters: String)] = [
            "left": (123, "\u{F702}"), "right": (124, "\u{F703}"),
            "escape": (53, "\u{1B}"), "delete": (51, "\u{7F}")
        ]
        guard let key = keys[name] else { log("debugKey 不认识的键：\(name)"); return }
        guard let window = await mainWindow() else { log("debugKey 找不到窗口"); return }
        try? await Task.sleep(for: .milliseconds(600))
        log("debugKey \(name) 前 \(state())")
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil,
                                           characters: key.characters, charactersIgnoringModifiers: key.characters,
                                           isARepeat: false, keyCode: key.keyCode) else {
            log("debugKey 造不出 \(name) 事件"); return
        }
        NSApp.sendEvent(event)
        try? await Task.sleep(for: .milliseconds(800))
        log("debugKey \(name) 后 \(state())")
    }

/// 后台启动时窗口虽然建好了，`isVisible` 还是 false，得先激活再找，否则一律「找不到窗口」。
@MainActor
static func mainWindow() async -> NSWindow? {
        NSApp.activate(ignoringOtherApps: true)
        for _ in 0..<40 {
            let candidates = NSApp.windows.filter { $0.contentView != nil && $0.frame.width > 200 }
            if let window = candidates.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) {
                window.makeKeyAndOrderFront(nil)
                return window
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return nil
    }
}

/// 验收用：往当前第一响应者（SwiftUI 的 TextField 字段编辑器）注入一串真实按键。
/// 用 `-debugType "测试\n"` 模拟「打字后按回车」：`\n` 当成回车。
/// 和 DebugKey 一样走 `NSApp.sendEvent`，会经过正常的按键分发，能验证焦点到底在不在输入框上。
enum DebugType {
    private static func log(_ text: String) {
        print(text)
        fflush(stdout)
    }

    @MainActor
    static func run(_ text: String, state: @escaping () -> String) async {
        guard let window = await DebugKey.mainWindow() else { log("debugType 找不到窗口"); return }
        try? await Task.sleep(for: .milliseconds(400))
        log("debugType \(text.replacingOccurrences(of: "\n", with: "⏎")) 前：\(state()) 首响应者=\(String(describing: window.firstResponder))")
        for char in text {
            let isReturn = char == "\n"
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                               timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil,
                                               characters: isReturn ? "\r" : String(char),
                                               charactersIgnoringModifiers: isReturn ? "\r" : String(char),
                                               isARepeat: false, keyCode: isReturn ? 36 : 0) else {
                log("debugType 造不出按键：\(char)"); continue
            }
            NSApp.sendEvent(event)
            try? await Task.sleep(for: .milliseconds(40))
        }
        try? await Task.sleep(for: .milliseconds(500))
        log("debugType \(text.replacingOccurrences(of: "\n", with: "⏎")) 后：\(state()) 首响应者=\(String(describing: window.firstResponder))")
    }
}
