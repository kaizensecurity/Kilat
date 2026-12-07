import AppKit
import ServiceManagement

// Flipped container so controls can be laid out top-down.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

// ------------------------------------------------------- big power button

/// The official-app style circular toggle: ring + power glyph, white when
/// connected, dim gray when disconnected.
final class PowerButton: NSView {
    enum State { case off, on, busy }
    var state: State = .off { didSet { needsDisplay = (oldValue != state) } }
    var onClick: (() -> Void)?
    private var pressed = false

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseDown(with event: NSEvent) {
        pressed = true
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let wasPressed = pressed
        pressed = false
        needsDisplay = true
        if wasPressed, bounds.contains(convert(event.locationInWindow, from: nil)) {
            onClick?()
        }
    }

    private func tintedPowerImage(side: CGFloat, color: NSColor) -> NSImage {
        let cfg = NSImage.SymbolConfiguration(pointSize: side * 0.40, weight: .regular)
        guard let sym = NSImage(systemSymbolName: "power", accessibilityDescription: nil)?
                .withSymbolConfiguration(cfg) else {
            return NSImage(size: NSSize(width: side, height: side))
        }
        let size = sym.size
        let out = NSImage(size: size)
        out.lockFocus()
        sym.draw(in: NSRect(origin: .zero, size: size))
        color.set()
        NSRect(origin: .zero, size: size).fill(using: .sourceAtop)
        out.unlockFocus()
        return out
    }

    override func draw(_ dirtyRect: NSRect) {
        let side = min(bounds.width, bounds.height)
        let origin = NSPoint(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2)
        let ringRect = NSRect(origin: origin, size: NSSize(width: side, height: side))
            .insetBy(dx: 5, dy: 5)

        let accent = NSColor(calibratedWhite: 1.0, alpha: 1.0)
        let dim = NSColor(calibratedWhite: 1.0, alpha: 0.30)

        switch state {
        case .off:
            accent.setStroke()
            let ring = NSBezierPath(ovalIn: ringRect)
            ring.lineWidth = 4
            ring.stroke()
            let img = tintedPowerImage(side: side, color: dim)
            img.draw(in: NSRect(x: ringRect.midX - img.size.width / 2,
                                y: ringRect.midY - img.size.height / 2,
                                width: img.size.width, height: img.size.height),
                     from: .zero, operation: .sourceOver, fraction: pressed ? 0.5 : 1.0)
        case .on:
            // soft glow, then filled white disc with dark glyph (official look)
            NSGraphicsContext.current?.saveGraphicsState()
            let glow = NSShadow()
            glow.shadowColor = NSColor(calibratedWhite: 1.0, alpha: 0.55)
            glow.shadowBlurRadius = 22
            glow.shadowOffset = NSSize(width: 0, height: 0)
            glow.set()
            accent.setFill()
            NSBezierPath(ovalIn: ringRect).fill()
            NSGraphicsContext.current?.restoreGraphicsState()
            let dark = NSColor(calibratedWhite: 0.10, alpha: 1.0)
            let img = tintedPowerImage(side: side, color: dark)
            img.draw(in: NSRect(x: ringRect.midX - img.size.width / 2,
                                y: ringRect.midY - img.size.height / 2,
                                width: img.size.width, height: img.size.height),
                     from: .zero, operation: .sourceOver, fraction: pressed ? 0.7 : 1.0)
        case .busy:
            NSColor(calibratedWhite: 1.0, alpha: 0.45).setStroke()
            let ring = NSBezierPath(ovalIn: ringRect)
            ring.lineWidth = 4
            ring.setLineDash([6, 6], count: 2, phase: 0)
            ring.stroke()
            let img = tintedPowerImage(side: side,
                                       color: NSColor(calibratedWhite: 1.0, alpha: 0.45))
            img.draw(in: NSRect(x: ringRect.midX - img.size.width / 2,
                                y: ringRect.midY - img.size.height / 2,
                                width: img.size.width, height: img.size.height),
                     from: .zero, operation: .sourceOver, fraction: 1.0)
        }
    }
}

// ------------------------------------------------------------------ app

final class AppDelegate: NSObject, NSApplicationDelegate {

    // menu bar
    var statusItem: NSStatusItem!
    // window + controls
    var window: NSWindow?
    var powerButton: PowerButton!
    var statusLabel: NSTextField!
    var ipLabel: NSTextField!
    var modeLabel: NSTextField!
    var officialNote: NSTextField!
    var gearButton: NSButton!
    var traceButton: NSButton!
    var quitButton: NSButton!

    var busy = false
    var st: [String: Any] = ["up": false]        // parsed from `kilat state`
    var info: [String: Any] = [:]                // parsed from `kilat ipinfo`
    var timer: Timer?
    var lastInfoFetch = Date.distantPast

    let stateDir = NSHomeDirectory() + "/.config/kilat"

    let modeKeys = ["tun", "http", "socks", "l4-http", "l4-socks"]
    let modeTitles = [
        "System VPN (TUN)",
        "HTTP proxy",
        "SOCKS5 proxy",
        "L4 HTTP (faster)",
        "L4 SOCKS (faster)",
    ]
    let modeBlurbs = [
        "System-wide VPN — every app, every protocol, like the official app.",
        "HTTP proxy for apps that honor system proxy settings.",
        "SOCKS5 proxy — point individual apps at socks5://127.0.0.1:1088.",
        "L4 HTTP proxy — TCP-only, no UDP; measurably faster than HTTP mode.",
        "L4 SOCKS proxy — TCP-only, no UDP; measurably faster than SOCKS mode.",
    ]

    var scriptPath: String {
        let candidates = [
            NSHomeDirectory() + "/workspace/kilat/kilat",
            "/opt/homebrew/bin/kilat",
            "/usr/local/bin/kilat",
        ]
        for c in candidates where FileManager.default.isExecutableFile(atPath: c) {
            return c
        }
        return candidates[0]
    }

    var mode: String {
        get { UserDefaults.standard.string(forKey: "proxyMode") ?? "tun" }
        set { UserDefaults.standard.set(newValue, forKey: "proxyMode") }
    }

    var useDNS: Bool {
        get {
            // default ON: the official app always routes DNS through the VPN
            if UserDefaults.standard.object(forKey: "useDNS") == nil { return true }
            return UserDefaults.standard.bool(forKey: "useDNS")
        }
        set { UserDefaults.standard.set(newValue, forKey: "useDNS") }
    }

    // ------------------------------------------------------------ lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        buildWindow()
        refreshStatus()
        timer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            self?.refreshStatus()
        }
        showWindow()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showWindow() }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false   // menu bar app: closing the window keeps it running
    }

    func showWindow() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func togglePanel() {
        if let w = window, w.isVisible {
            w.orderOut(nil)
        } else {
            showWindow()
        }
    }

    // ------------------------------------------------------------- state

    var isUp: Bool { (st["up"] as? Bool) ?? false }
    var curMode: String { (st["mode"] as? String) ?? mode }
    var curPort: Int { (st["port"] as? Int) ?? 0 }
    var selfCheck: String { (st["selfcheck"] as? String) ?? "" }

    func statusText() -> String {
        if busy { return "Connecting…" }
        if !isUp { return "Disconnected" }
        if selfCheck == "ok" || selfCheck.isEmpty { return "Connected" }
        return "Connected"
    }

    func ipText() -> String {
        if busy { return "" }
        guard isUp else { return "Tap the button to connect" }
        let ip = (info["ip"] as? String) ?? ""
        let colo = (info["colo"] as? String) ?? ""
        let warp = (info["warp"] as? String) ?? ""
        if ip.isEmpty { return "Connecting…" }
        var s = ip
        if !colo.isEmpty { s += "  ·  " + colo }
        if warp == "on" || warp == "plus" { s += "  ·  warp " + warp }
        return s
    }

    func loginEnabled() -> Bool {
        if #available(macOS 13.0, *) { return SMAppService.mainApp.status == .enabled }
        return false
    }

    func syncUI() {
        rebuildMenu()
        updateWindow()
    }

    // ------------------------------------------------------------ menu bar

    func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            let img = NSImage(systemSymbolName: "globe", accessibilityDescription: "Kilat")
            img?.isTemplate = true
            button.image = img
            button.target = self
            button.action = #selector(statusClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        updateIcon()
    }

    @objc func statusClicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            statusItem.menu = buildOptionsMenu()
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            togglePanel()
        }
    }

    func updateIcon() {
        // official behavior: bright globe when connected, dim when not
        statusItem.button?.alphaValue = isUp ? 1.0 : 0.35
        statusItem.button?.toolTip = "Kilat — " + statusText()
    }

    func buildOptionsMenu() -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false

        let header = NSMenuItem(title: "Kilat — " + statusText(), action: nil, keyEquivalent: "")
        header.isEnabled = false
        m.addItem(header)

        if officialAppRunning() {
            let warn = NSMenuItem(title: "⚠️ Official app is also running", action: nil, keyEquivalent: "")
            warn.isEnabled = false
            m.addItem(warn)
        }

        m.addItem(.separator())

        let toggle = NSMenuItem(title: busy ? "Working…" : (isUp ? "Disconnect" : "Connect"),
                                action: #selector(toggleTunnel), keyEquivalent: "")
        toggle.target = self
        toggle.isEnabled = !busy
        m.addItem(toggle)

        let modeItem = NSMenuItem(title: "Mode", action: nil, keyEquivalent: "")
        let modeMenu = NSMenu()
        modeMenu.autoenablesItems = false
        for (i, key) in modeKeys.enumerated() {
            let it = NSMenuItem(title: modeTitles[i], action: #selector(menuPickMode(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = key
            it.state = (mode == key) ? .on : .off
            it.isEnabled = !busy
            modeMenu.addItem(it)
        }
        modeItem.submenu = modeMenu
        m.addItem(modeItem)

        let dns = NSMenuItem(title: "Use 1.1.1.1 DNS", action: #selector(toggleDNS), keyEquivalent: "")
        dns.target = self
        dns.state = useDNS ? .on : .off
        dns.isEnabled = !busy
        m.addItem(dns)

        m.addItem(.separator())

        let trace = NSMenuItem(title: "Check Trace", action: #selector(checkTrace), keyEquivalent: "")
        trace.target = self
        trace.isEnabled = !busy
        m.addItem(trace)

        let login = NSMenuItem(title: "Start at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = loginEnabled() ? .on : .off
        m.addItem(login)

        m.addItem(.separator())

        let about = NSMenuItem(title: "About Kilat", action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        m.addItem(about)

        m.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Kilat", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        m.addItem(quit)

        return m
    }

    @objc func rebuildMenu() {
        updateIcon()
    }

    // -------------------------------------------------------------- window

    func buildWindow() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 520),
                         styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "Kilat"
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = NSColor(calibratedWhite: 0.10, alpha: 1.0)
        w.center()

        let root = FlippedView(frame: NSRect(x: 0, y: 0, width: 360, height: 520))
        root.autoresizingMask = [.width, .height]
        w.contentView?.addSubview(root)

        // top wordmark
        let brand = NSTextField(labelWithString: "K I L A T")
        brand.frame = NSRect(x: 0, y: 30, width: 360, height: 18)
        brand.alignment = .center
        brand.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        brand.textColor = NSColor(calibratedWhite: 1.0, alpha: 0.55)
        root.addSubview(brand)

        // big power toggle
        powerButton = PowerButton(frame: NSRect(x: 110, y: 84, width: 140, height: 140))
        powerButton.onClick = { [weak self] in self?.toggleTunnel() }
        root.addSubview(powerButton)

        // status + ip
        statusLabel = NSTextField(labelWithString: "Disconnected")
        statusLabel.frame = NSRect(x: 20, y: 252, width: 320, height: 30)
        statusLabel.alignment = .center
        statusLabel.font = NSFont.systemFont(ofSize: 22, weight: .semibold)
        statusLabel.textColor = .white
        root.addSubview(statusLabel)

        ipLabel = NSTextField(labelWithString: "")
        ipLabel.frame = NSRect(x: 20, y: 288, width: 320, height: 20)
        ipLabel.alignment = .center
        ipLabel.font = NSFont.systemFont(ofSize: 12.5)
        ipLabel.textColor = NSColor(calibratedWhite: 1.0, alpha: 0.60)
        ipLabel.lineBreakMode = .byTruncatingTail
        root.addSubview(ipLabel)

        modeLabel = NSTextField(wrappingLabelWithString: "")
        modeLabel.frame = NSRect(x: 40, y: 318, width: 280, height: 34)
        modeLabel.alignment = .center
        modeLabel.font = NSFont.systemFont(ofSize: 11)
        modeLabel.textColor = NSColor(calibratedWhite: 1.0, alpha: 0.38)
        modeLabel.maximumNumberOfLines = 2
        root.addSubview(modeLabel)

        officialNote = NSTextField(labelWithString: "⚠️  The official 1.1.1.1 app is also running")
        officialNote.frame = NSRect(x: 20, y: 360, width: 320, height: 18)
        officialNote.alignment = .center
        officialNote.font = NSFont.systemFont(ofSize: 11)
        officialNote.textColor = .systemOrange
        officialNote.isHidden = true
        root.addSubview(officialNote)

        // bottom control row: settings / trace / quit
        gearButton = iconButton(symbol: "gearshape", tip: "Mode, DNS, login…")
        gearButton.frame = NSRect(x: 116, y: 452, width: 34, height: 30)
        gearButton.target = self
        gearButton.action = #selector(showOptionsMenu)
        root.addSubview(gearButton)

        traceButton = iconButton(symbol: "arrow.triangle.2.circlepath", tip: "Check trace")
        traceButton.frame = NSRect(x: 163, y: 452, width: 34, height: 30)
        traceButton.target = self
        traceButton.action = #selector(checkTrace)
        root.addSubview(traceButton)

        quitButton = iconButton(symbol: "power", tip: "Quit Kilat")
        quitButton.frame = NSRect(x: 210, y: 452, width: 34, height: 30)
        quitButton.target = self
        quitButton.action = #selector(quitApp)
        root.addSubview(quitButton)

        window = w
        updateWindow()
    }

    func iconButton(symbol: String, tip: String) -> NSButton {
        let b = NSButton(title: "", target: nil, action: nil)
        b.isBordered = false
        b.bezelStyle = .regularSquare
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
        img?.isTemplate = true
        b.image = img
        b.contentTintColor = NSColor(calibratedWhite: 1.0, alpha: 0.55)
        b.toolTip = tip
        return b
    }

    func updateWindow() {
        guard window != nil else { return }
        statusLabel.stringValue = statusText()
        statusLabel.textColor = isUp ? .white
            : NSColor(calibratedWhite: 1.0, alpha: 0.75)
        ipLabel.stringValue = ipText()
        powerButton.state = busy ? .busy : (isUp ? .on : .off)
        powerButton.alphaValue = busy ? 0.6 : 1.0
        let shownMode = isUp ? curMode : mode
        if let idx = modeKeys.firstIndex(of: shownMode) {
            modeLabel.stringValue = modeTitles[idx] + "  ·  " + modeBlurbs[idx]
        }
        gearButton.isEnabled = !busy
        traceButton.isEnabled = !busy
        officialNote.isHidden = !officialAppRunning()
    }

    // ------------------------------------------------------------ actions

    @objc func toggleTunnel() {
        if busy { return }
        if isUp { disconnect() } else { connect() }
    }

    @objc func showOptionsMenu() {
        let menu = buildOptionsMenu()
        let p = NSPoint(x: 0, y: (window?.contentView?.bounds.height ?? 0))
        menu.popUp(positioning: nil, at: p, in: window?.contentView)
    }

    // -------------------------------------------------------------- about

    var aboutWindow: NSWindow?

    @objc func showAbout() {
        if aboutWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 340, height: 170),
                             styleMask: [.titled, .closable],
                             backing: .buffered, defer: false)
            w.title = "About Kilat"
            w.appearance = NSAppearance(named: .darkAqua)
            w.backgroundColor = NSColor(calibratedWhite: 0.10, alpha: 1.0)
            w.isReleasedWhenClosed = false

            let root = FlippedView(frame: NSRect(x: 0, y: 0, width: 340, height: 170))
            w.contentView?.addSubview(root)

            let name = NSTextField(labelWithString: "Kilat")
            name.frame = NSRect(x: 0, y: 30, width: 340, height: 30)
            name.alignment = .center
            name.font = NSFont.systemFont(ofSize: 22, weight: .semibold)
            name.textColor = .white
            root.addSubview(name)

            let by = NSTextField(labelWithString: "Built by Kaizen")
            by.frame = NSRect(x: 0, y: 72, width: 340, height: 20)
            by.alignment = .center
            by.font = NSFont.systemFont(ofSize: 13, weight: .medium)
            by.textColor = NSColor(calibratedWhite: 1.0, alpha: 0.85)
            root.addSubview(by)

            let link = NSTextField(labelWithString: "https://x.com/overflow_kaizen")
            link.frame = NSRect(x: 0, y: 102, width: 340, height: 18)
            link.font = NSFont.systemFont(ofSize: 12)
            link.isSelectable = true
            link.allowsEditingTextAttributes = true
            let para = NSMutableParagraphStyle()
            para.alignment = .center
            let attr = NSMutableAttributedString(string: "https://x.com/overflow_kaizen")
            attr.addAttributes([.link: URL(string: "https://x.com/overflow_kaizen")!,
                                .foregroundColor: NSColor.systemBlue,
                                .paragraphStyle: para],
                               range: NSRange(location: 0, length: attr.length))
            link.attributedStringValue = attr
            root.addSubview(link)

            aboutWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        aboutWindow?.center()
        aboutWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func menuPickMode(_ sender: NSMenuItem) {
        pickMode(sender.representedObject as? String)
    }

    func pickMode(_ key: String?) {
        guard !busy, let key, key != mode else { return }
        mode = key
        syncUI()
        if isUp {
            // apply immediately: down + up with the new mode
            busy = true
            syncUI()
            flushUI()
            runTool(["down"]) { [weak self] ok, out in
                guard let self else { return }
                if !ok {
                    self.busy = false
                    self.showAlert("Reconnect failed", out)
                    self.refreshStatus()
                    return
                }
                self.startUp { ok2, out2 in
                    self.busy = false
                    if !ok2 { self.showAlert("Reconnect failed", out2) }
                    self.refreshStatus()
                }
            }
        }
    }

    @objc func toggleDNS() {
        useDNS = !useDNS
        syncUI()
    }

    @objc func toggleLogin() {
        if #available(macOS 13.0, *) {
            do {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                } else {
                    try SMAppService.mainApp.register()
                }
            } catch {
                showAlert("Start at Login", error.localizedDescription)
            }
            syncUI()
        }
    }

    @objc func checkTrace() {
        guard !busy else { return }
        busy = true
        syncUI()
        flushUI()
        runTool(["trace"]) { [weak self] ok, out in
            guard let self else { return }
            self.busy = false
            if ok {
                self.showAlert("kilat trace", out)
            } else {
                self.showAlert("Trace failed", out)
            }
            self.refreshStatus()
        }
    }

    @objc func quitApp() { NSApp.terminate(nil) }

    func flushUI() {
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }

    // ------------------------------------------------------- tool plumbing

    func connect() {
        let script = scriptPath
        guard FileManager.default.isExecutableFile(atPath: script) else {
            showAlert("kilat not found",
                      "Can't find the kilat script (looked in ~/workspace/kilat, /opt/homebrew/bin, /usr/local/bin).")
            return
        }
        guard FileManager.default.fileExists(atPath: stateDir + "/usque-config.json") else {
            showAlert("Not registered",
                      "Open Terminal and run:\n\n    kilat register\n\nthen try again.")
            return
        }
        busy = true
        syncUI()
        flushUI()
        startUp { [weak self] ok, out in
            guard let self else { return }
            self.busy = false
            if !ok { self.showAlert("Connect failed", out) }
            self.refreshStatus()
            self.fetchInfo()
        }
    }

    func startUp(completion: @escaping (Bool, String) -> Void) {
        var args = ["up", "--mode", mode]
        if mode == "tun" {
            // tun sets 1.1.1.1 DNS by default (official-app behavior)
            if !useDNS { args.append("--no-dns") }
        } else if useDNS {
            args.append("--dns")
        }
        runTool(args, completion: completion)
    }

    func disconnect() {
        busy = true
        syncUI()
        flushUI()
        runTool(["down"]) { [weak self] ok, out in
            guard let self else { return }
            self.busy = false
            self.info = [:]
            if !ok { self.showAlert("Disconnect failed", out) }
            self.refreshStatus()
        }
    }

    /// tun mode needs root (utun creation + system routes) → macOS admin
    /// prompt; proxy modes, state and trace run as the user, no prompt.
    func needsAdmin(_ args: [String]) -> Bool {
        if args.first == "down" { return ((st["mode"] as? String) ?? "") == "tun" }
        if args.first == "up" {
            var m = "tun" // script default
            if let i = args.firstIndex(of: "--mode"), i + 1 < args.count { m = args[i + 1] }
            return m == "tun"
        }
        return false
    }

    func runTool(_ args: [String], completion: @escaping (Bool, String) -> Void) {
        if needsAdmin(args) {
            let quoted = args.map { "'\($0)'" }.joined(separator: " ")
            runAdmin("KITAT_DIR='\(stateDir)' '\(scriptPath)' \(quoted)", completion: completion)
            return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: scriptPath)
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["KITAT_DIR"] = stateDir
        p.environment = env
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        do { try p.run() } catch {
            completion(false, "could not run kilat: \(error.localizedDescription)")
            return
        }
        DispatchQueue.global(qos: .utility).async {
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            var text = String(data: outData, encoding: .utf8) ?? ""
            let errText = String(data: errData, encoding: .utf8) ?? ""
            if !errText.isEmpty {
                if !text.isEmpty { text += "\n" }
                text += errText
            }
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            let trimmed = lines.suffix(12).joined(separator: "\n")
            DispatchQueue.main.async {
                completion(p.terminationStatus == 0, trimmed)
            }
        }
    }

    // ------------------------------------------------- privileged execution

    func escapeForAppleScript(_ s: String) -> String {
        return s.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
    }

    func runAdmin(_ shellCommand: String, completion: @escaping (Bool, String) -> Void) {
        let src = "do shell script \"\(escapeForAppleScript(shellCommand))\" with administrator privileges"
        var appleErr: NSDictionary?
        let script = NSAppleScript(source: src)
        var result: NSAppleEventDescriptor?
        if let s = script {
            result = s.executeAndReturnError(&appleErr)
        } else {
            completion(false, "NSAppleScript unavailable")
            return
        }
        if let e = appleErr {
            let msg = (e[NSAppleScript.errorMessage] as? String) ?? "unknown error"
            completion(false, msg)
        } else {
            completion(true, result?.stringValue ?? "")
        }
    }

    // ------------------------------------------------------------- status

    func runScript(_ args: [String], parseJSON: Bool,
                   done: @escaping ([String: Any]) -> Void) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: self.scriptPath)
            p.arguments = args
            var env = ProcessInfo.processInfo.environment
            env["KITAT_DIR"] = self.stateDir
            p.environment = env
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            var parsed: [String: Any] = [:]
            do {
                try p.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                if parseJSON,
                   let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                    parsed = obj
                }
            } catch { /* keep defaults */ }
            DispatchQueue.main.async { done(parsed) }
        }
    }

    func refreshStatus() {
        runScript(["state"], parseJSON: true) { [weak self] parsed in
            guard let self else { return }
            let wasUp = self.isUp
            self.st = parsed.isEmpty ? ["up": false] : parsed
            self.syncUI()
            if self.isUp, !wasUp { self.fetchInfo() }
            if self.isUp, Date().timeIntervalSince(self.lastInfoFetch) > 30 {
                self.fetchInfo()
            }
        }
    }

    func fetchInfo() {
        lastInfoFetch = Date()
        runScript(["ipinfo"], parseJSON: true) { [weak self] parsed in
            guard let self else { return }
            self.info = parsed
            self.updateWindow()
        }
    }

    // ------------------------------------------------- official app notice

    func daemonRunning() -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        p.arguments = ["-x", "CloudflareWARP"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run(); p.waitUntilExit(); return p.terminationStatus == 0 }
        catch { return false }
    }

    func officialAppRunning() -> Bool {
        if NSWorkspace.shared.runningApplications.contains(where: {
            $0.bundleIdentifier == "com.cloudflare.1dot1dot1dot1.macos"
        }) {
            return true
        }
        return daemonRunning()
    }

    // -------------------------------------------------------------- alerts

    func showAlert(_ title: String, _ info: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = info.isEmpty ? "(no output)" : info
        a.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }
}

// -------------------------------------------------------------------- main

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
