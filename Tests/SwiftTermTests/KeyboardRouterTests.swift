#if os(macOS)
import AppKit
import Testing
@testable import SwiftTerm

/// `TerminalKeyboardRouter` serves `TerminalView` and views whose terminal
/// runs elsewhere. A remote view sends `TerminalKeyEvent.hostKey` to the
/// other side, which calls `Terminal.sendHostKey`.
@MainActor
struct KeyboardRouterTests {
    private final class Capture: TerminalDelegate {
        var sent: [UInt8] = []
        func send(source: Terminal, data: ArraySlice<UInt8>) { sent += data }
    }

    private final class ViewCapture: TerminalViewDelegate {
        var sent: [UInt8] = []
        func send(source: TerminalView, data: ArraySlice<UInt8>) { sent += data }
        func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
        func setTerminalTitle(source: TerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
        func scrolled(source: TerminalView, position: Double) {}
        func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    }

    /// The function keys that the Mac router produces.
    static let routedKeys: [KittyFunctionalKey] = [
        .escape, .enter, .tab, .backspace, .insert, .delete, .up, .down, .left, .right,
        .home, .end, .pageUp, .pageDown,
        .f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12, .f13, .f14, .f15, .f16,
        .f17, .f18, .f19, .f20, .f21, .f22, .f23, .f24, .f25, .f26, .f27, .f28, .f29, .f30,
        .f31, .f32, .f33, .f34, .f35,
        .menu, .capsLock, .scrollLock, .printScreen, .pause,
        .keypad0, .keypad1, .keypad2, .keypad3, .keypad4, .keypad5, .keypad6, .keypad7, .keypad8,
        .keypad9, .keypadDecimal, .keypadDivide, .keypadMultiply, .keypadSubtract, .keypadAdd,
        .keypadEnter, .keypadEqual, .keypadSeparator,
        .keypadLeft, .keypadRight, .keypadUp, .keypadDown, .keypadPageUp, .keypadPageDown,
        .keypadHome, .keypadEnd, .keypadInsert, .keypadDelete, .keypadBegin,
        .leftShift, .rightShift, .leftControl, .rightControl, .leftAlt, .rightAlt,
        .leftSuper, .rightSuper,
    ]

    /// A key sent as host fields encodes to the bytes that the router's
    /// own encoder gives, in every keyboard mode.
    @Test func hostKeyFieldsEncodeLikeTheRouter() throws {
        let flagSets: [KittyKeyboardFlags] = [[], [.disambiguate], [.disambiguate, .reportEvents, .reportAlternates, .reportAllKeys, .reportText]]
        var compared = 0
        for flags in flagSets {
            for applicationCursor in [false, true] {
                let capture = Capture()
                let terminal = Terminal(delegate: capture)
                terminal.feed(text: "\u{1b}[?1\(applicationCursor ? "h" : "l")\u{1b}[>\(flags.rawValue)u")
                for key in Self.routedKeys {
                    for modifiers in [KittyKeyboardModifiers(), [.shift, .ctrl]] {
                        let event = KittyKeyEvent(key: .functional(key), modifiers: modifiers, eventType: .press,
                                                  text: nil, shiftedKey: nil, baseLayoutKey: nil)
                        let encoder = KittyKeyboardEncoder(flags: flags, applicationCursor: applicationCursor,
                                                           applicationKeypad: false, backspaceSendsControlH: false)
                        let expected = encoder.encode(event) ?? []
                        let fields = try #require(Terminal.hostKeyFields(for: key), "\(key) has no host fields")
                        capture.sent = []
                        let routed = TerminalKeyEvent(event: event, backspaceSendsControlH: false)
                        terminal.sendHostKey(key: fields.key, code: fields.code, modifiers: routed.modifiers,
                                             eventType: routed.eventType, text: nil)
                        #expect(capture.sent == expected, "\(key) \(modifiers) flags \(flags.rawValue)")
                        compared += 1
                    }
                }
            }
        }
        #expect(compared == 3 * 2 * Self.routedKeys.count * 2)
    }

    /// Records what the router sends.
    private final class RecordingHost: NSView, TerminalKeyboardHost {
        var keyboardModes = TerminalKeyboardModes()
        var optionAsMetaKey = true
        var pressAndHoldShowsAccentMenu = false
        var backspaceSendsControlH = false
        var shouldSendCommandKeyToTerminal: ((NSEvent) -> Bool)?
        var swapsHorizontalArrowKeys: Bool { false }
        var keys: [(event: TerminalKeyEvent, bytes: [UInt8])] = []
        var bytes: [[UInt8]] = []

        func keyboardRouterKeyDown(_ event: NSEvent) {}
        func keyboardRouter(send event: TerminalKeyEvent, bytes: [UInt8]) { keys.append((event, bytes)) }
        func keyboardRouter(send bytes: [UInt8]) { self.bytes.append(bytes) }
        func keyboardRouter(sendText text: String) { bytes.append(Array(text.utf8)) }
        func keyboardRouterScrollPage(up: Bool) {}

        /// Stands in for the input context of AppKit.
        var interpret: ((NSEvent) -> Void)?
        override func interpretKeyEvents(_ eventArray: [NSEvent]) { eventArray.forEach { interpret?($0) } }
    }

    /// A held text key repeats and its repeats do not go to the input
    /// context, which shows the press-and-hold accent menu and discards them.
    @Test func heldTextKeyRepeatsWithoutTheInputContext() throws {
        func key(_ characters: String, code: UInt16, isARepeat: Bool) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                          windowNumber: 0, context: nil, characters: characters,
                                          charactersIgnoringModifiers: characters, isARepeat: isARepeat,
                                          keyCode: code))
        }
        for flags: KittyKeyboardFlags in [[], [.disambiguate]] {
            let host = RecordingHost(frame: .zero)
            host.keyboardModes = TerminalKeyboardModes(kittyFlags: flags)
            let router = TerminalKeyboardRouter(host: host)
            var interpreted = 0
            var commits = true
            host.interpret = { event in
                interpreted += 1
                if commits { router.insertText(event.characters ?? "") }
            }
            router.keyDown(try key("a", code: 0, isARepeat: false))
            router.keyDown(try key("a", code: 0, isARepeat: true))
            router.keyDown(try key("a", code: 0, isARepeat: true))
            #expect(interpreted == 1, "flags \(flags.rawValue)")
            #expect(host.keys.map(\.bytes) + host.bytes == [[0x61], [0x61], [0x61]], "flags \(flags.rawValue)")

            // The host can keep the accent menu: the repeats then go to
            // the input context.
            host.pressAndHoldShowsAccentMenu = true
            router.keyDown(try key("a", code: 0, isARepeat: true))
            #expect(interpreted == 2, "flags \(flags.rawValue)")
            host.pressAndHoldShowsAccentMenu = false
            interpreted = 1

            // A key that the input method did not commit as text stays
            // with the input method while it repeats.
            commits = false
            router.keyDown(try key("e", code: 14, isARepeat: false))
            router.keyDown(try key("e", code: 14, isARepeat: true))
            #expect(interpreted == 3, "flags \(flags.rawValue)")

            // A commit of other text than the key gives (an input method)
            // does not let the key bypass the input method.
            host.interpret = { _ in
                interpreted += 1
                router.insertText("あ")
            }
            router.keyDown(try key("a", code: 0, isARepeat: false))
            router.keyDown(try key("a", code: 0, isARepeat: true))
            #expect(interpreted == 5, "flags \(flags.rawValue)")
        }
    }

    /// Without the kitty protocol, Control and Option-as-Meta keys send
    /// their legacy bytes with the key, so that a host whose terminal runs
    /// elsewhere can encode the key again if the modes changed.
    @Test func legacyTextKeysComeWithTheKey() throws {
        let host = RecordingHost(frame: .zero)
        let router = TerminalKeyboardRouter(host: host)
        func key(_ characters: String, _ ignoringModifiers: String, _ flags: NSEvent.ModifierFlags,
                 code: UInt16) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                          windowNumber: 0, context: nil, characters: characters,
                                          charactersIgnoringModifiers: ignoringModifiers, isARepeat: false,
                                          keyCode: code))
        }
        router.keyDown(try key("\u{17}", "w", .control, code: 13))
        router.keyDown(try key("\u{0}", " ", .control, code: 49))
        router.keyDown(try key("∑", "w", .option, code: 13))
        #expect(host.bytes.isEmpty)
        #expect(host.keys.map(\.bytes) == [[0x17], [0], [0x1b, 0x77]])
        #expect(host.keys.map(\.event.modifiers) == [4, 4, 2])
        #expect(host.keys.allSatisfy { !$0.event.isText && $0.event.eventType == 1 })
    }

    /// DECBKM makes Backspace send BS, as the host setting does, and the
    /// mode reaches a remote host through `hostInputModes`.
    @Test func backarrowKeyModeSendsControlH() {
        let host = RecordingHost(frame: .zero)
        let router = TerminalKeyboardRouter(host: host)
        router.doCommand(#selector(NSResponder.deleteBackward(_:)))
        host.keyboardModes = TerminalKeyboardModes(backarrowKeyMode: true)
        router.doCommand(#selector(NSResponder.deleteBackward(_:)))
        #expect(host.keys.map(\.bytes) + host.bytes == [[0x7f], [8]])

        let (view, capture) = view(feed: "\u{1b}[?67h")
        #expect(view.withTerminal { TerminalKeyboardModes(hostInputModes: $0.hostInputModes).backarrowKeyMode })
        view.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(capture.sent == [8])
    }

    private func view(feed text: String) -> (TerminalView, ViewCapture) {
        let view = TerminalView(frame: NSRect(x: 0, y: 0, width: 480, height: 200))
        let capture = ViewCapture()
        view.terminalDelegate = capture
        view.feed(text: text)
        return (view, capture)
    }

    private func arrow(left: Bool, type: NSEvent.EventType = .keyDown) throws -> NSEvent {
        let scalar = UnicodeScalar(UInt32(left ? NSLeftArrowFunctionKey : NSRightArrowFunctionKey))!
        let text = String(scalar)
        return try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [.function, .numericPad],
                                             timestamp: 0, windowNumber: 0, context: nil, characters: text,
                                             charactersIgnoringModifiers: text, isARepeat: false,
                                             keyCode: left ? 123 : 124))
    }

    /// DECSET 1243 swaps the arrow keys that the user types in a right-to-left
    /// paragraph, not only `sendKeyLeft()`.
    @Test func typedArrowsSwapInRightToLeftParagraphs() throws {
        let (view, capture) = view(feed: "אב")
        view.keyDown(with: try arrow(left: true))
        #expect(capture.sent == EscapeSequences.moveLeftNormal)

        view.withTerminal { $0.bidiArrowKeySwap = true }
        capture.sent = []
        view.keyDown(with: try arrow(left: true))
        #expect(capture.sent == EscapeSequences.moveRightNormal)
        capture.sent = []
        view.keyDown(with: try arrow(left: false))
        #expect(capture.sent == EscapeSequences.moveLeftNormal)

        // Left-to-right text keeps the arrows.
        let (latin, latinCapture) = self.view(feed: "ab")
        latin.withTerminal { $0.bidiArrowKeySwap = true }
        latin.keyDown(with: try arrow(left: true))
        #expect(latinCapture.sent == EscapeSequences.moveLeftNormal)
    }

    /// The release of a swapped arrow reports the key that its press
    /// reported, also when the swap ends while the key is held.
    @Test func swappedArrowReleaseMatchesItsPress() throws {
        // Kitty flags 3: disambiguate and report event types.
        let (view, capture) = view(feed: "אב\u{1b}[>3u")
        view.withTerminal { $0.bidiArrowKeySwap = true }
        view.keyDown(with: try arrow(left: true))
        let press = String(decoding: capture.sent, as: UTF8.self)
        #expect(press.hasSuffix("C"), "press \(press.debugDescription)")

        view.withTerminal { $0.bidiArrowKeySwap = false }
        capture.sent = []
        view.keyUp(with: try arrow(left: true, type: .keyUp))
        let release = String(decoding: capture.sent, as: UTF8.self)
        #expect(release == "\u{1b}[1;1:3C")

        // A new press uses the current swap state.
        capture.sent = []
        view.keyDown(with: try arrow(left: true))
        view.keyUp(with: try arrow(left: true, type: .keyUp))
        #expect(String(decoding: capture.sent, as: UTF8.self) == "\u{1b}[D\u{1b}[1;1:3D")
    }

    /// Records the events that go to the input system.
    private final class RecordingView: TerminalView {
        var interpreted: [NSEvent] = []
        override func interpretKeyEvents(_ eventArray: [NSEvent]) {
            interpreted += eventArray
        }
    }

    /// While an input method composes text, a key goes to it first, also
    /// without the kitty protocol.
    @Test func keysGoToTheInputMethodWhileItComposes() throws {
        let view = RecordingView(frame: NSRect(x: 0, y: 0, width: 480, height: 200))
        let capture = ViewCapture()
        view.terminalDelegate = capture
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0),
                           replacementRange: NSRange(location: NSNotFound, length: 0))
        view.keyDown(with: try arrow(left: true))
        #expect(view.interpreted.count == 1)
        #expect(capture.sent.isEmpty)

        view.unmarkText()
        view.keyDown(with: try arrow(left: true))
        #expect(view.interpreted.count == 1)
        #expect(capture.sent == EscapeSequences.moveLeftNormal)
    }

    /// A program that set modifyOtherKeys (tmux asks for level 2) gets the
    /// modifiers that the legacy bytes lose; without it the keys are as before.
    @Test func modifyOtherKeysKeepsTheModifiersOfReturnAndControlKeys() throws {
        func key(_ characters: String, ignoring: String, code: UInt16,
                 modifiers: NSEvent.ModifierFlags) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                                          windowNumber: 0, context: nil, characters: characters,
                                          charactersIgnoringModifiers: ignoring, isARepeat: false, keyCode: code))
        }
        let shiftReturn = try key("\r", ignoring: "\r", code: 36, modifiers: .shift)
        let controlReturn = try key("\r", ignoring: "\r", code: 36, modifiers: .control)
        let controlA = try key("\u{1}", ignoring: "a", code: 0, modifiers: .control)

        func sent(_ event: NSEvent, modes: TerminalKeyboardModes) -> [UInt8] {
            let host = RecordingHost(frame: .zero)
            host.keyboardModes = modes
            let router = TerminalKeyboardRouter(host: host)
            host.interpret = { _ in router.doCommand(#selector(NSResponder.insertNewline(_:))) }
            router.keyDown(event)
            return (host.keys.map(\.bytes) + host.bytes).flatMap { $0 }
        }

        let level2 = TerminalKeyboardModes(modifyOtherKeys: 2)
        #expect(sent(shiftReturn, modes: level2) == Array("\u{1b}[27;2;13~".utf8))
        #expect(sent(controlReturn, modes: level2) == Array("\u{1b}[27;5;13~".utf8))
        #expect(sent(controlA, modes: level2) == Array("\u{1b}[27;5;97~".utf8))

        let csiU = TerminalKeyboardModes(modifyOtherKeys: 2, formatOtherKeys: 1)
        #expect(sent(shiftReturn, modes: csiU) == Array("\u{1b}[13;2u".utf8))

        let legacy = TerminalKeyboardModes()
        #expect(sent(shiftReturn, modes: legacy) == [0x0d])
        #expect(sent(controlA, modes: legacy) == [0x01])

        // Control+1 has no legacy byte: nothing without modifyOtherKeys, the key with it.
        let controlOne = try key("1", ignoring: "1", code: 18, modifiers: .control)
        #expect(sent(controlOne, modes: legacy).isEmpty)
        #expect(sent(controlOne, modes: level2) == Array("\u{1b}[27;5;49~".utf8))

        let kitty = TerminalKeyboardModes(kittyFlags: [.disambiguate], modifyOtherKeys: 2)
        #expect(sent(shiftReturn, modes: kitty) == Array("\u{1b}[13;2u".utf8))
    }

    /// The modes a remote view reads from `Terminal.hostInputModes`.
    @Test func hostInputModesCarryModifyOtherKeys() {
        let terminal = Terminal(delegate: Capture())
        terminal.feed(text: "\u{1b}[>4;2m\u{1b}[>4;1f")
        let modes = TerminalKeyboardModes(hostInputModes: terminal.hostInputModes)
        #expect(modes.modifyOtherKeys == 2)
        #expect(modes.formatOtherKeys == 1)
    }

    /// The view reads the level the program set.
    @Test func terminalViewReportsModifyOtherKeys() {
        let view = TerminalView(frame: CGRect(origin: .zero, size: .init(width: 640, height: 320)))
        view.feed(text: "\u{1b}[>4;2m")
        let deadline = Date(timeIntervalSinceNow: 2)
        while view.keyboardModes.modifyOtherKeys != 2, Date() < deadline {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        #expect(view.keyboardModes.modifyOtherKeys == 2)
    }
}
#endif
