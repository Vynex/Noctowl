import AppKit

/// User preferences, plus the end time of a running timer (saved so it survives a crash or restart).
enum Prefs {
    static let minutesRange = 1...720
    private static var store: UserDefaults { .standard }

    static var timerMinutes: Int {
        get {
            let m = store.integer(forKey: "timerMinutes")  // 0 when never set
            return minutesRange.contains(m) ? m : 15
        }
        set { store.set(newValue, forKey: "timerMinutes") }
    }

    static var optionClickStartsTimer: Bool {
        get { store.bool(forKey: "optionClickStartsTimer") }
        set { store.set(newValue, forKey: "optionClickStartsTimer") }
    }

    static var sleepAfterTimer: Bool {
        get { store.object(forKey: "sleepAfterTimer") as? Bool ?? true }
        set { store.set(newValue, forKey: "sleepAfterTimer") }
    }

    static var sleepWithExternalDisplay: Bool {
        get { store.bool(forKey: "sleepWithExternalDisplay") }
        set { store.set(newValue, forKey: "sleepWithExternalDisplay") }
    }

    static var timerEnd: Date? {
        get { store.object(forKey: "timerEnd") as? Date }
        set { store.set(newValue, forKey: "timerEnd") }
    }
}

/// The small settings window. Changes are saved as they're made.
final class SettingsWindow: NSObject, NSTextFieldDelegate {
    private let field = NSTextField()
    private let stepper = NSStepper()
    private let toggleChoice = NSButton(radioButtonWithTitle: "Turn on or off", target: nil, action: nil)
    private let timerChoice = NSButton(radioButtonWithTitle: "Start a timer", target: nil, action: nil)
    private let sleepChoice = NSButton(checkboxWithTitle: "Put my Mac to sleep", target: nil, action: nil)
    private let externalChoice = NSButton(
        checkboxWithTitle: "Even with an external display", target: nil, action: nil)
    private lazy var window = makeWindow()

    func show() {
        if !window.isVisible {
            setMinutes(Prefs.timerMinutes)
            toggleChoice.state = Prefs.optionClickStartsTimer ? .off : .on
            timerChoice.state = Prefs.optionClickStartsTimer ? .on : .off
            sleepChoice.state = Prefs.sleepAfterTimer ? .on : .off
            externalChoice.state = Prefs.sleepWithExternalDisplay ? .on : .off
            externalChoice.isEnabled = Prefs.sleepAfterTimer
            window.center()
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let formatter = NumberFormatter()
        formatter.allowsFloats = false
        field.formatter = formatter
        field.alignment = .right
        field.delegate = self
        field.widthAnchor.constraint(equalToConstant: 52).isActive = true

        stepper.minValue = Double(Prefs.minutesRange.lowerBound)
        stepper.maxValue = Double(Prefs.minutesRange.upperBound)
        stepper.valueWraps = false
        stepper.target = self
        stepper.action = #selector(stepped)

        for button in [toggleChoice, timerChoice] {
            button.target = self
            button.action = #selector(chose)
        }

        sleepChoice.target = self
        sleepChoice.action = #selector(choseSleep)
        externalChoice.target = self
        externalChoice.action = #selector(choseExternal)

        let indent = NSView()
        indent.widthAnchor.constraint(equalToConstant: 12).isActive = true
        let sleeping = NSStackView(views: [sleepChoice, NSStackView(views: [indent, externalChoice])])
        sleeping.orientation = .vertical
        sleeping.alignment = .leading

        let length = NSStackView(views: [field, stepper, NSTextField(labelWithString: "minutes")])
        length.spacing = 6
        let choices = NSStackView(views: [toggleChoice, timerChoice])
        choices.orientation = .vertical
        choices.alignment = .leading

        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "Timer length:"), length],
            [NSTextField(labelWithString: "Option-click:"), choices],
            [NSTextField(labelWithString: "Timer ends, lid closed:"), sleeping],
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.row(at: 0).yPlacement = .center
        grid.rowSpacing = 14
        grid.translatesAutoresizingMaskIntoConstraints = false

        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Noctowl Settings"
        window.isReleasedWhenClosed = false
        let content = NSView()
        content.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            grid.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            grid.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
        ])
        window.contentView = content
        window.setContentSize(content.fittingSize)
        return window
    }

    private func setMinutes(_ m: Int) {
        field.integerValue = m
        stepper.integerValue = m
    }

    @objc private func stepped() {
        Prefs.timerMinutes = stepper.integerValue
        field.integerValue = stepper.integerValue
    }

    @objc private func chose() { Prefs.optionClickStartsTimer = timerChoice.state == .on }

    @objc private func choseSleep() {
        Prefs.sleepAfterTimer = sleepChoice.state == .on
        externalChoice.isEnabled = Prefs.sleepAfterTimer
    }

    @objc private func choseExternal() { Prefs.sleepWithExternalDisplay = externalChoice.state == .on }

    func controlTextDidChange(_ n: Notification) {
        guard let m = Int(field.stringValue), Prefs.minutesRange.contains(m) else { return }
        Prefs.timerMinutes = m
        stepper.integerValue = m
    }

    /// Replaces anything empty or out of range with the last good value.
    func controlTextDidEndEditing(_ n: Notification) { setMinutes(Prefs.timerMinutes) }
}
