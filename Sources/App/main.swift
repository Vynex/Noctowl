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

/// Option 2: the background helper approved in System Settings.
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

/// Option 1: a sudoers rule that allows exactly `pmset disablesleep 0|1`.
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

// MARK: - One-time permission setup

/// Runs a shell command with the standard macOS admin password prompt. Call on the main thread.
func runAsAdmin(_ shell: String) -> Bool {
    let escaped = shell.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    var error: NSDictionary?
    NSAppleScript(source: "do shell script \"\(escaped)\" with administrator privileges")?
        .executeAndReturnError(&error)
    return error == nil
}

func installSudoersRule() -> Bool {
    let user = NSUserName()
    guard user.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil else { return false }
    let rule = "\(user) ALL=(root) NOPASSWD: /usr/bin/pmset disablesleep 0, /usr/bin/pmset disablesleep 1"
    return runAsAdmin("""
    set -e; T=$(mktemp); printf '%s\\n' '\(rule)' > "$T"; /usr/sbin/visudo -cf "$T"; \
    /usr/bin/install -m 0440 -o root -g wheel "$T" \(sudoersPath); rm -f "$T"
    """)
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
    let toggle = NSMenuItem(title: "Keep my Mac Awake", action: #selector(toggleSleep), keyEquivalent: "")
    let login = NSMenuItem(title: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")
    var allowClicks = 0  // "Allow in System Settings" clicks this session
    let remove = NSMenuItem(title: "Remove Permissions", action: #selector(removePermission), keyEquivalent: "")

    func applicationDidFinishLaunching(_ n: Notification) {
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        for i in [toggle, login, remove] { i.target = self }
        menu.addItem(toggle)
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(remove)
        menu.addItem(NSMenuItem(title: "Quit Noctowl", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        refresh()
    }

    func menuWillOpen(_ menu: NSMenu) { refresh() }

    var shownOn: Bool?        // what the menu bar icon currently shows
    var animation: Timer?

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
        show(on)
    }

    /// Shows the icon for `on`. When the state just changed, the slash draws itself in (turning off)
    /// or out (turning on), like the system's own Bluetooth and Wi-Fi icons.
    func show(_ on: Bool) {
        animation?.invalidate()
        animation = nil
        let previous = shownOn
        shownOn = on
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

    @objc func toggleSleep() {
        let target = !sleepDisabled()
        apply(target)
    }

    func apply(_ target: Bool) {
        DispatchQueue.global().async {
            let result = applyWithoutPrompt(target)
            DispatchQueue.main.async {
                switch result {
                case .ok: self.refresh()
                case .needsPermission: self.offerSetup(retry: target)
                case .helperUnresponsive: self.offerRepair(retry: target)
                }
            }
        }
    }

    func offerSetup(retry target: Bool) {
        let allow = "Allow in System Settings (recommended):"
        let password = "Use Password:"
        var text = "Setting up the helper requires your permission. You only need to do this once.\n\n"
            + "• \(allow) Enable Noctowl under Login Items → Background App Activity.\n\n"
            + "• \(password) Type in your Mac password once."
        if allowClicks > 0 {
            text += "\n\nHaving Trouble? Try switching Noctowl OFF and ON once in the System Settings. Restart Noctowl afterwards."
        }
        let r = alert(
            "Allow Noctowl to keep your Mac awake?", text,
            buttons: ["Allow in System Settings", "Use Password", "Cancel"],
            bold: [allow, password])
        switch r {
        case .alertFirstButtonReturn:
            allowClicks += 1
            try? helperService.register()
            // macOS remembers an earlier approval, so this can enable the helper without a prompt.
            if helperService.status == .enabled { apply(target) }
            else { SMAppService.openSystemSettingsLoginItems() }
        case .alertSecondButtonReturn:
            if installSudoersRule() { apply(target) }
        default: break
        }
    }

    func offerRepair(retry target: Bool) {
        let r = alert(
            "Noctowl is allowed, but its helper isn't responding",
            "Try switching Noctowl OFF and ON again under Login Items → Background App Activity.",
            buttons: ["Open System Settings", "Use Password", "Cancel"])
        switch r {
        case .alertFirstButtonReturn: SMAppService.openSystemSettingsLoginItems()
        case .alertSecondButtonReturn:
            if installSudoersRule() { apply(target) }
        default: break
        }
    }

    @objc func toggleLogin() {
        let svc = SMAppService.mainApp
        if svc.status == .enabled { try? svc.unregister() } else { try? svc.register() }
        refresh()
    }

    @objc func removePermission() {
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
            _ = alert("Permission removed", "Noctowl will ask again the next time you use it. Sleep settings were not changed.")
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
