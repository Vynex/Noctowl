import AppKit
import ServiceManagement

let sudoersPath = "/etc/sudoers.d/noctowl"

func statusName(_ s: SMAppService.Status) -> String {
    switch s {
    case .notRegistered: return "notRegistered"
    case .enabled: return "enabled"
    case .requiresApproval: return "requiresApproval"
    case .notFound: return "notFound"
    @unknown default: return "unknown"
    }
}

// MARK: - Reading state

/// Current `pmset disablesleep` state. No special permission needed.
func sleepDisabled() -> Bool {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
    p.arguments = ["-g"]
    let pipe = Pipe()
    p.standardOutput = pipe
    guard (try? p.run()) != nil else { return false }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    let out = String(decoding: data, as: UTF8.self)
    return out.split(separator: "\n").contains {
        $0.contains("SleepDisabled") && $0.trimmingCharacters(in: .whitespaces).hasSuffix("1")
    }
}

// MARK: - Changing state (never prompts; returns false if no permission is set up)

var helperService: SMAppService { SMAppService.daemon(plistName: helperPlistName) }

/// The background helper approved in System Settings.
func callHelper(_ on: Bool) -> Bool {
    let conn = NSXPCConnection(machServiceName: helperMachServiceName, options: .privileged)
    conn.remoteObjectInterface = NSXPCInterface(with: NoctowlHelperProtocol.self)
    conn.resume()
    defer { conn.invalidate() }
    let sem = DispatchSemaphore(value: 0)
    var ok = false
    guard let proxy = conn.remoteObjectProxyWithErrorHandler({ NSLog("Noctowl: helper call failed: %@", "\($0)"); sem.signal() }) as? NoctowlHelperProtocol
    else { return false }
    proxy.setSleepDisabled(on) { ok = $0; sem.signal() }
    if sem.wait(timeout: .now() + 5) == .timedOut { NSLog("Noctowl: helper call timed out") }
    return ok
}

/// Older versions could instead install a sudoers rule allowing exactly `pmset disablesleep 0|1`.
/// It's no longer offered, but still honoured for people who have it.
func setViaSudo(_ on: Bool) -> Bool {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
    p.arguments = ["-n", "/usr/bin/pmset", "disablesleep", on ? "1" : "0"]
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return false }
    p.waitUntilExit()
    return p.terminationStatus == 0
}

func hasPermission() -> Bool {
    helperService.status == .enabled || FileManager.default.fileExists(atPath: sudoersPath)
}

enum ApplyResult { case ok, needsPermission, helperUnresponsive }

func applyWithoutPrompt(_ on: Bool) -> ApplyResult {
    let helperEnabled = helperService.status == .enabled
    NSLog("Noctowl: helper status=%@ sudoersRule=%@", statusName(helperService.status),
          FileManager.default.fileExists(atPath: sudoersPath) ? "yes" : "no")
    if helperEnabled && callHelper(on) { return .ok }
    if setViaSudo(on) { return .ok }
    guard helperEnabled else { return .needsPermission }
    // Approved but not answering (e.g. a stale registration): refresh it once and retry.
    NSLog("Noctowl: helper enabled but unresponsive, re-registering")
    try? helperService.unregister()
    try? helperService.register()
    Thread.sleep(forTimeInterval: 1)
    if helperService.status == .enabled && callHelper(on) { return .ok }
    return .helperUnresponsive
}

// MARK: - Sleeping after a timer

func lidClosed() -> Bool {
    let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
    defer { IOObjectRelease(root) }
    let value = IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)
    return value?.takeRetainedValue() as? Bool ?? false
}

func externalDisplayConnected() -> Bool {
    var ids = [CGDirectDisplayID](repeating: 0, count: 16)
    var count: UInt32 = 0
    guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return false }
    return ids.prefix(Int(count)).contains { CGDisplayIsBuiltin($0) == 0 }
}

/// Puts the Mac to sleep now. Needs no special permission.
func sleepNow() {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
    p.arguments = ["sleepnow"]
    try? p.run()
}

// MARK: - Dialogs and admin commands

/// Runs a shell command with the standard macOS admin password prompt. Call on the main thread.
func runAsAdmin(_ shell: String) -> Bool {
    let escaped = shell.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    var error: NSDictionary?
    NSAppleScript(source: "do shell script \"\(escaped)\" with administrator privileges")?
        .executeAndReturnError(&error)
    return error == nil
}

func alert(_ title: String, _ text: String, buttons: [String] = ["OK"], bold: [String] = [])
    -> NSApplication.ModalResponse
{
    NSApp.activate(ignoringOtherApps: true)
    let a = NSAlert()
    a.messageText = title
    if bold.isEmpty {
        a.informativeText = text
    } else {
        // NSAlert's own text can't be styled, so draw the body in an accessory view.
        let size = NSFont.smallSystemFontSize
        let attr = NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.labelColor,
        ])
        for phrase in bold {
            let r = (text as NSString).range(of: phrase)
            if r.location != NSNotFound { attr.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: size), range: r) }
        }
        let label = NSTextField(wrappingLabelWithString: "")
        label.attributedStringValue = attr
        label.preferredMaxLayoutWidth = 308
        // Ask the field itself how tall the wrapped text is (it includes its own padding).
        let height = label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: 308, height: CGFloat.greatestFiniteMagnitude)).height
            ?? label.fittingSize.height
        label.frame = NSRect(x: 0, y: 0, width: 308, height: ceil(height) + 4)
        a.accessoryView = label
    }
    buttons.forEach { a.addButton(withTitle: $0) }
    return a.runModal()
}

// MARK: - App

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let toggle = NSMenuItem(title: "Keep My Mac Awake", action: #selector(toggleSleep), keyEquivalent: "")
    let login = NSMenuItem(title: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")
    let menu = NSMenu()
    let timeLeft = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let timed = NSMenuItem(title: "", action: #selector(startTimer), keyEquivalent: "")
    let settings = NSMenuItem(title: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
    let settingsWindow = SettingsWindow()
    var expiryFailureShown = false
    var nextExpiryAttempt = Date.distantPast
    var allowClicks = 0  // "Allow in System Settings" clicks this session
    let remove = NSMenuItem(title: "Remove Permissions", action: #selector(removePermission), keyEquivalent: "")

    func applicationDidFinishLaunching(_ n: Notification) {
        menu.delegate = self
        menu.autoenablesItems = false
        for i in [toggle, timed, login, settings, remove] { i.target = self }
        timeLeft.isEnabled = false
        menu.addItem(toggle)
        menu.addItem(timeLeft)
        menu.addItem(timed)
        menu.addItem(.separator())
        menu.addItem(login)
        menu.addItem(settings)
        menu.addItem(.separator())
        menu.addItem(remove)
        menu.addItem(NSMenuItem(title: "Quit Noctowl", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        // Not assigned to item.menu, so that we see each click first (see iconClicked).
        item.button?.target = self
        item.button?.action = #selector(iconClicked)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        refresh()

        // Checks a running timer. An end time that passed while we weren't running counts too.
        let tick = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.checkTimer() }
        RunLoop.main.add(tick, forMode: .common)
        checkTimer()
    }

    /// Quitting ends a timer early, since nothing would be left to turn it off.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard Prefs.timerEnd != nil, sleepDisabled() else { return .terminateNow }
        if applyWithoutPrompt(false) == .ok {
            Prefs.timerEnd = nil
            return .terminateNow
        }
        let r = alert(
            "Noctowl couldn't turn off Keep My Mac Awake",
            "Your Mac will stay awake if you quit now.",
            buttons: ["Don't Quit", "Quit Anyway"])
        return r == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }

    func checkTimer() {
        updateTimerItems()
        guard let end = Prefs.timerEnd, Date() >= end, Date() >= nextExpiryAttempt, !busy else { return }
        guard sleepDisabled() else {  // already turned off some other way
            Prefs.timerEnd = nil
            refresh()
            return
        }
        busy = true
        DispatchQueue.global().async {
            let result = applyWithoutPrompt(false)
            DispatchQueue.main.async {
                self.busy = false
                if result == .ok {
                    Prefs.timerEnd = nil
                    self.expiryFailureShown = false
                    self.refresh()
                    if Prefs.sleepAfterTimer && lidClosed()
                        && (Prefs.sleepWithExternalDisplay || !externalDisplayConnected()) { sleepNow() }
                    return
                }
                // Keep the end time so that we try again, but only interrupt once.
                self.nextExpiryAttempt = Date() + 30
                if !self.expiryFailureShown {
                    self.expiryFailureShown = true
                    _ = alert(
                        "The timer ended, but your Mac is still being kept awake",
                        "Noctowl couldn't turn it off and will keep trying. You can also switch it off from the menu.")
                }
            }
        }
    }

    func updateTimerItems() {
        let minutes = Prefs.timerMinutes
        timed.title = "Keep My Mac Awake for \(minutes) \(minutes == 1 ? "Minute" : "Minutes")"
        if let end = Prefs.timerEnd {
            timeLeft.isHidden = false
            timeLeft.title = "Turns off in \(max(1, Int(ceil(end.timeIntervalSinceNow / 60)))) min"
        } else {
            timeLeft.isHidden = true
        }
    }

    @objc func startTimer() {
        guard !busy else { return }
        apply(true, minutes: Prefs.timerMinutes)
    }

    @objc func showSettings() { settingsWindow.show() }

    func menuWillOpen(_ menu: NSMenu) { refresh() }

    /// Option-click toggles straight away; any other click opens the menu.
    @objc func iconClicked() {
        // Check the keyboard too: the click event may not carry the modifier.
        let flags = NSEvent.modifierFlags.union(NSApp.currentEvent?.modifierFlags ?? [])
        if flags.contains(.option) {
            flip(bouncing: true, minutes: Prefs.optionClickStartsTimer ? Prefs.timerMinutes : nil)
        } else {
            item.menu = menu
            item.button?.performClick(nil)  // returns once the menu closes
            item.menu = nil
        }
    }

    var shownOn: Bool?        // what the menu bar icon currently shows
    var animation: Timer?
    var busy = false          // a change has been asked for and isn't finished
    var afterBounce: (() -> Void)?

    /// Slash animation frames (30, about 17 ms apart), in drawing order; incomplete if the images are
    /// missing, in which case we just swap icons.
    static let frameCount = 30
    lazy var frames: [NSImage] = (1...App.frameCount).compactMap { NSImage(named: "MenuFrame\($0)") }.map {
        $0.isTemplate = true
        $0.accessibilityDescription = "Noctowl"
        return $0
    }

    func icon(on: Bool) -> NSImage? {
        let image = NSImage(named: on ? "MenuOn" : "MenuOff")
            ?? NSImage(systemSymbolName: on ? "moon.zzz.fill" : "moon.zzz", accessibilityDescription: "Noctowl")
        image?.isTemplate = true
        image?.accessibilityDescription = "Noctowl"
        return image
    }

    func refresh() {
        let on = sleepDisabled()
        toggle.state = on ? .on : .off
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        remove.isEnabled = hasPermission()
        if !on && !busy { Prefs.timerEnd = nil }
        updateTimerItems()
        show(on)
    }

    /// Shows the icon for `on`. When the state just changed, the slash draws itself in (turning off)
    /// or out (turning on), like the system's own Bluetooth and Wi-Fi icons.
    func show(_ on: Bool) {
        let previous = shownOn
        shownOn = on
        if previous == on && animation != nil { return }  // let it finish
        animation?.invalidate()
        animation = nil
        guard let previous, previous != on, frames.count == App.frameCount,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        else {
            item.button?.image = icon(on: on)
            return
        }
        let sequence = on ? Array(frames.reversed()) : frames
        var step = 0
        let timer = Timer(timeInterval: 0.017, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            if step < sequence.count {
                self.item.button?.image = sequence[step]
                step += 1
            } else {
                self.item.button?.image = self.icon(on: on)
                timer.invalidate()
                self.animation = nil
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        animation = timer
    }

    /// A springy squeeze of the current icon, repeated while a change is in progress. It says
    /// "working on it" without claiming the state has changed yet.
    func bounce() {
        guard let base = item.button?.image, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        else { return }
        animation?.invalidate()
        let start = Date()
        let timer = Timer(timeInterval: 0.017, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let elapsed = Date().timeIntervalSince(start)
            if elapsed >= 0.3, let done = self.afterBounce {
                self.item.button?.image = base
                timer.invalidate()
                self.animation = nil
                self.afterBounce = nil
                done()
                return
            }
            let t = elapsed.truncatingRemainder(dividingBy: 0.6)
            let scale = 1 - 0.2 * exp(-t / 0.09) * sin(2 * .pi * t / 0.22)
            let image = NSImage(size: base.size, flipped: false) { rect in
                let w = rect.width * scale, h = rect.height * scale
                base.draw(in: NSRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h))
                return true
            }
            image.isTemplate = true
            image.accessibilityDescription = "Noctowl"
            self.item.button?.image = image
        }
        RunLoop.main.add(timer, forMode: .common)
        animation = timer
    }

    @objc func toggleSleep() { flip(bouncing: false) }

    /// Turns it off if it's on. Otherwise turns it on, for `minutes` if given.
    func flip(bouncing: Bool, minutes: Int? = nil) {
        guard !busy else { return }  // still working on the last one
        let target = !sleepDisabled()
        apply(target, minutes: target ? minutes : nil, bouncing: bouncing)
    }

    func apply(_ target: Bool, minutes: Int? = nil, bouncing: Bool = false) {
        busy = true
        if bouncing { bounce() }
        DispatchQueue.global().async {
            let result = applyWithoutPrompt(target)
            DispatchQueue.main.async {
                let finish = {
                    self.busy = false
                    if result == .ok {
                        // Turning off, or on with no timer, cancels any running one.
                        Prefs.timerEnd = minutes.map { Date() + TimeInterval($0 * 60) }
                        self.expiryFailureShown = false
                        self.nextExpiryAttempt = .distantPast
                    }
                    self.refresh()  // draws the slash in or out if the state really changed
                    switch result {
                    case .ok: break
                    case .needsPermission: self.offerSetup(retry: target, minutes: minutes)
                    case .helperUnresponsive: self.offerRepair()
                    }
                }
                if self.animation == nil { finish() } else { self.afterBounce = finish }
            }
        }
    }

    func offerSetup(retry target: Bool, minutes: Int?) {
        var text = "Enable Noctowl under Login Items → Background App Activity. You only need to do this once."
        if allowClicks > 0 {
            text += "\n\nHaving Trouble? Try switching Noctowl OFF and ON once in the System Settings. Restart Noctowl afterwards."
        }
        let r = alert(
            "Allow Noctowl to keep your Mac awake?", text,
            buttons: ["Allow in System Settings", "Cancel"])
        guard r == .alertFirstButtonReturn else { return }
        allowClicks += 1
        try? helperService.register()
        // macOS remembers an earlier approval, so this can enable the helper without a prompt.
        if helperService.status == .enabled { apply(target, minutes: minutes) }
        else { SMAppService.openSystemSettingsLoginItems() }
    }

    func offerRepair() {
        let r = alert(
            "Noctowl is allowed, but its helper isn't responding",
            "Try switching Noctowl OFF and ON again under Login Items → Background App Activity.",
            buttons: ["Open System Settings", "Cancel"])
        if r == .alertFirstButtonReturn { SMAppService.openSystemSettingsLoginItems() }
    }

    @objc func toggleLogin() {
        let svc = SMAppService.mainApp
        if svc.status == .enabled { try? svc.unregister() } else { try? svc.register() }
        refresh()
    }

    @objc func removePermission() {
        // A running timer needs the permission to turn itself off, so end it first.
        var endedTimer = false
        if Prefs.timerEnd != nil, applyWithoutPrompt(false) == .ok {
            Prefs.timerEnd = nil
            endedTimer = true
        }
        let hadHelper = helperService.status == .enabled
        try? helperService.unregister()
        if FileManager.default.fileExists(atPath: sudoersPath) {
            _ = runAsAdmin("rm -f \(sudoersPath)")
        }
        refresh()
        if hadHelper {
            // macOS remembers the approval, and apps can't clear it. Only the user can.
            let r = alert(
                "One more thing",
                """
                Noctowl's helper has been removed, but macOS still remembers that you allowed it.

                To turn it OFF completely, open System Settings → Login Items & Extensions and switch Noctowl OFF. Until you do, Noctowl can be allowed again without asking.
                """,
                buttons: ["Open System Settings", "Not Now"])
            if r == .alertFirstButtonReturn { SMAppService.openSystemSettingsLoginItems() }
        } else {
            _ = alert("Permission removed", "Noctowl will ask again the next time you use it. "
                + (endedTimer ? "The running timer was ended." : "Sleep settings were not changed."))
        }
    }
}

// Diagnostic: `Noctowl --status` prints what macOS reports, then exits.
if CommandLine.arguments.contains("--status") {
    print("helper: \(statusName(helperService.status))")
    print("openAtLogin: \(statusName(SMAppService.mainApp.status))")
    exit(0)
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
