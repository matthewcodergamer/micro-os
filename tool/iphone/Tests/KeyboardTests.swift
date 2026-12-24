import XCTest

/// Misty's browser edition in the iPhone's own Safari, with the iPhone's own
/// keyboard. The simulator is not a phone (it is faster and has the Mac's
/// memory), but its Safari and its keyboard are the real ones.
final class KeyboardTests: XCTestCase {
    private let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
    private let out = ProcessInfo.processInfo.environment["OUT"] ?? "/tmp/iphone"

    override func setUp() { continueAfterFailure = true }

    private func shot(_ name: String) {
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
    }

    private func note(_ line: String) {
        let url = URL(fileURLWithPath: "\(out)/report.txt")
        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try? (old + line + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    private func open(_ app: String, wait seconds: TimeInterval) {
        // On a busy Mac Safari sometimes comes up black, without its toolbar.
        for attempt in 1...3 {
            safari.terminate()
            Thread.sleep(forTimeInterval: 2)
            safari.launch()
            _ = safari.wait(for: .runningForeground, timeout: 30)
            Thread.sleep(forTimeInterval: 3)
            // seed.html skips the first-run questions, then goes to Misty.
            XCUIDevice.shared.system.open(URL(string: "http://localhost:8080/seed.html?open=\(app)")!)
            if safari.webViews.firstMatch.waitForExistence(timeout: 30) { break }
            note("\(app): Safari did not open the page, attempt \(attempt)")
        }
        Thread.sleep(forTimeInterval: seconds)
    }

    private func tap(_ x: CGFloat, _ y: CGFloat) {
        safari.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
    }

    /// Safari's own first-run tips lie over the page.
    private func dismissTips() {
        for name in ["Close", "close", "Dismiss", "xmark", "Not Now", "Continue"] {
            let button = safari.buttons[name]
            if button.exists && button.isHittable { button.tap(); Thread.sleep(forTimeInterval: 1) }
        }
    }

    private var keyboard: Bool {
        // The first keyboard ever shown comes with a tip about swiping.
        let tip = safari.buttons["Continue"]
        if tip.exists { tip.tap() }
        let keys = safari.keyboards.firstMatch
        return keys.exists && keys.frame.height > 150 && keys.frame.minY < safari.frame.maxY - 100
    }

    private func check(_ name: String, tapAt: (CGFloat, CGFloat), type text: String) {
        dismissTips()
        shot("\(name)-1-open")
        let before = keyboard
        tap(tapAt.0, tapAt.1)
        Thread.sleep(forTimeInterval: 2.5)
        let first = keyboard
        shot("\(name)-2-tapped")
        if !first {
            tap(tapAt.0, tapAt.1)
            Thread.sleep(forTimeInterval: 2.5)
        }
        let up = keyboard
        note("\(name): keyboard before the tap \(before), after one tap \(first), after two \(up)")
        if up {
            for letter in text {
                let key = letter == "\n" ? safari.keyboards.buttons["Return"] : safari.keyboards.keys[letter == " " ? "space" : String(letter)]
                if key.exists { key.tap() } else { note("\(name): no key for \(letter == "\n" ? "return" : String(letter))") }
            }
            Thread.sleep(forTimeInterval: 4)
            shot("\(name)-3-typed")
        }
        XCTAssertTrue(first, "\(name): one tap did not open the keyboard")
    }

    /// The first visit downloads everything and meets Safari's own tips.
    func test0WarmUp() {
        open("calculator", wait: 60)
        shot("warm-up-1")
        note("tips: \(safari.buttons.allElementsBoundByIndex.prefix(20).map { $0.label })")
        dismissTips()
        shot("warm-up-2")
    }

    func test1Terminal() {
        open("terminal", wait: 45)
        check("terminal", tapAt: (0.5, 0.45), type: "ls\n")
    }

    func test2NewNote() {
        open("notes", wait: 18)
        check("new-note", tapAt: (0.87, 0.82), type: "milk")
    }

    func test3Finder() {
        open("files", wait: 18)
        check("finder-search", tapAt: (0.5, 0.24), type: "note")
    }

    func test4OpenCode() {
        open("opencode", wait: 90)
        check("opencode", tapAt: (0.5, 0.55), type: "hi there")
        Thread.sleep(forTimeInterval: 15)
        shot("opencode-4-later")
        // Send it, as a person would, and see the answer.
        for name in ["Send", "send", "Return", "return"] where safari.keyboards.buttons[name].exists {
            safari.keyboards.buttons[name].tap()
            break
        }
        for i in 1...6 {
            Thread.sleep(forTimeInterval: 25)
            shot("opencode-5-answer-\(i * 25)s")
        }
    }
}
