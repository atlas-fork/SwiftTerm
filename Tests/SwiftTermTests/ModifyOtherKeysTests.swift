//
//  ModifyOtherKeysTests.swift
//
//  xterm's modifyOtherKeys (XTMODKEYS) and formatOtherKeys (XTFMTKEYS), as
//  XTerm Control Sequences (patch #411) and xterm's input.c define them.
//
import Testing
@testable import SwiftTerm

struct ModifyOtherKeysTests {
    private let esc = "\u{1b}"

    // MARK: Control sequences

    @Test func xtmodkeysSetsResetsAndDisablesModifyOtherKeys() {
        let (terminal, _) = TerminalTestHarness.makeTerminal()
        #expect(terminal.modifyOtherKeys == 0)

        terminal.feed(text: "\(esc)[>4;2m")
        #expect(terminal.modifyOtherKeys == 2)
        terminal.feed(text: "\(esc)[>4m")
        #expect(terminal.modifyOtherKeys == 0)

        terminal.feed(text: "\(esc)[>4;1m")
        #expect(terminal.modifyOtherKeys == 1)
        terminal.feed(text: "\(esc)[>m")
        #expect(terminal.modifyOtherKeys == 0)

        terminal.feed(text: "\(esc)[>4;2m")
        terminal.feed(text: "\(esc)[>4n")
        #expect(terminal.modifyOtherKeys == 0)
    }

    @Test func xtmodkeysIgnoresOtherResourcesAndUndefinedValues() {
        let (terminal, _) = TerminalTestHarness.makeTerminal()
        terminal.feed(text: "\(esc)[>4;2m")
        terminal.feed(text: "\(esc)[>1;2m")
        terminal.feed(text: "\(esc)[>4;5m")
        terminal.feed(text: "\(esc)[>2n")
        #expect(terminal.modifyOtherKeys == 2)
        // SGR is unaffected.
        terminal.feed(text: "\(esc)[1m")
        #expect(terminal.modifyOtherKeys == 2)
    }

    @Test func xtqmodkeysAnswersWithTheSequenceThatRestoresTheState() {
        let (terminal, delegate) = TerminalTestHarness.makeTerminal()
        terminal.feed(text: "\(esc)[>4;2m")
        delegate.clearSentData()
        terminal.feed(text: "\(esc)[?4m")
        #expect(delegate.sentData.flatMap { $0 } == Array("\(esc)[>4;2m".utf8))
    }

    @Test func xtfmtkeysSetsFormatOtherKeysAndDoesNotMoveTheCursor() {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 20, rows: 10)
        terminal.feed(text: "\(esc)[3;3H")
        terminal.feed(text: "\(esc)[>4;1f")
        #expect(terminal.formatOtherKeys == 1)
        TerminalTestHarness.assertCursor(terminal.buffer, col: 2, row: 2)
        terminal.feed(text: "\(esc)[>4f")
        #expect(terminal.formatOtherKeys == 0)
        // Plain HVP still moves the cursor.
        terminal.feed(text: "\(esc)[5;6f")
        TerminalTestHarness.assertCursor(terminal.buffer, col: 5, row: 4)
    }

    @Test func fullResetTurnsModifyOtherKeysOff() {
        let (terminal, _) = TerminalTestHarness.makeTerminal()
        terminal.feed(text: "\(esc)[>4;2m\(esc)[>4;1f")
        terminal.feed(text: "\(esc)c")
        #expect(terminal.modifyOtherKeys == 0)
        #expect(terminal.formatOtherKeys == 0)
    }

    @Test func hostInputModesCarryModifyOtherKeys() {
        let (terminal, _) = TerminalTestHarness.makeTerminal()
        terminal.feed(text: "\(esc)[>4;2m\(esc)[>4;1f")
        let modes = terminal.hostInputModes
        #expect((modes >> 17) & 3 == 2)
        #expect((modes >> 19) & 1 == 1)
    }

    // MARK: Encoding

    private func encode(_ key: KittyKey, _ modifiers: KittyKeyboardModifiers, level: Int, format: Int = 0,
                        shiftedKey: UnicodeScalar? = nil, flags: KittyKeyboardFlags = [],
                        eventType: KittyKeyboardEventType = .press, backspaceSendsControlH: Bool = false) -> String? {
        let encoder = KittyKeyboardEncoder(flags: flags, applicationCursor: false, applicationKeypad: false,
                                           backspaceSendsControlH: backspaceSendsControlH, modifyOtherKeys: level,
                                           formatOtherKeys: format)
        let event = KittyKeyEvent(key: key, modifiers: modifiers, eventType: eventType, text: nil,
                                  shiftedKey: shiftedKey, baseLayoutKey: nil)
        return encoder.encode(event).map { String(decoding: $0, as: UTF8.self) }
    }

    @Test func levelTwoKeepsTheModifiersOfReturnTabAndControlKeys() {
        #expect(encode(.functional(.enter), .shift, level: 2) == "\(esc)[27;2;13~")
        #expect(encode(.functional(.enter), .ctrl, level: 2) == "\(esc)[27;5;13~")
        #expect(encode(.functional(.tab), .shift, level: 2) == "\(esc)[27;2;9~")
        #expect(encode(.functional(.escape), .alt, level: 2) == "\(esc)[27;3;27~")
        #expect(encode(.unicode(97), .ctrl, level: 2) == "\(esc)[27;5;97~")
        #expect(encode(.unicode(97), [.ctrl, .shift], level: 2, shiftedKey: "A") == "\(esc)[27;6;65~")
        #expect(encode(.unicode(49), .ctrl, level: 2) == "\(esc)[27;5;49~")
        #expect(encode(.unicode(97), .alt, level: 2) == "\(esc)[27;3;97~")
    }

    @Test func levelTwoLeavesShiftedPunctuationAndControlBackspace() {
        #expect(encode(.unicode(49), .shift, level: 2, shiftedKey: "!") == "!")
        #expect(encode(.functional(.backspace), .ctrl, level: 2) == "\u{8}")
        #expect(encode(.functional(.backspace), .alt, level: 2) == "\(esc)[27;3;127~")
        #expect(encode(.functional(.enter), [], level: 2) == "\r")
    }

    @Test func levelOneEncodesOnlyWhatTheLegacyBytesLose() {
        #expect(encode(.functional(.enter), .shift, level: 1) == "\(esc)[27;2;13~")
        #expect(encode(.functional(.tab), .ctrl, level: 1) == "\(esc)[27;5;9~")
        #expect(encode(.unicode(97), .ctrl, level: 1) == "\u{1}")
        #expect(encode(.unicode(97), .alt, level: 1) == "\(esc)[27;3;97~")
        #expect(encode(.unicode(97), [.ctrl, .shift], level: 1, shiftedKey: "A") == "\(esc)[27;6;65~")
        #expect(encode(.unicode(49), .ctrl, level: 1) == "\(esc)[27;5;49~")
        #expect(encode(.unicode(49), .shift, level: 1, shiftedKey: "!") == "!")
        #expect(encode(.functional(.backspace), .alt, level: 1) == "\(esc)\u{7f}")
    }

    @Test func levelOneLeavesKeysThatTypeAControlCharacter() {
        #expect(encode(.unicode(32), .ctrl, level: 1) == "\u{0}")
        #expect(encode(.unicode(50), .ctrl, level: 1) == "\u{0}")
        #expect(encode(.unicode(32), [.ctrl, .alt], level: 1) == "\(esc)[27;7;32~")
        #expect(encode(.functional(.tab), .shift, level: 1) == "\(esc)[Z")
        #expect(encode(.unicode(32), .ctrl, level: 2) == "\(esc)[27;5;32~")
    }

    /// xterm's backarrow toggle: with DECBKM off Backspace is DEL and Control makes it BS.
    @Test func backspaceFollowsTheBackarrowToggle() {
        #expect(encode(.functional(.backspace), [.ctrl, .shift], level: 2) == "\(esc)[27;6;8~")
        #expect(encode(.functional(.backspace), .shift, level: 2) == "\(esc)[27;2;127~")
        #expect(encode(.functional(.backspace), .shift, level: 2, backspaceSendsControlH: true) == "\(esc)[27;2;8~")
        #expect(encode(.functional(.backspace), [.ctrl, .shift], level: 2, backspaceSendsControlH: true) == "\(esc)[27;2;127~")
    }

    @Test func xtfmtkeysAfterAColonSgrInTheSameFeed() {
        let (terminal, _) = TerminalTestHarness.makeTerminal()
        terminal.feed(text: "\(esc)[4:3m\(esc)[>4;1f")
        #expect(terminal.formatOtherKeys == 1)
    }

    @Test func formatOtherKeysOneSendsCsiU() {
        #expect(encode(.functional(.enter), .shift, level: 2, format: 1) == "\(esc)[13;2u")
        #expect(encode(.unicode(97), .ctrl, level: 2, format: 1) == "\(esc)[97;5u")
    }

    @Test func offAndCursorKeysKeepTheirEncoding() {
        #expect(encode(.functional(.enter), .shift, level: 0) == "\r")
        // Cursor and function keys carry their modifiers already.
        for key: KittyFunctionalKey in [.up, .f1, .delete, .keypadEnter] {
            #expect(encode(.functional(key), [.shift, .ctrl], level: 2) == encode(.functional(key), [.shift, .ctrl], level: 0))
        }
        #expect(encode(.functional(.enter), .shift, level: 2, eventType: .release) == nil)
    }

    @Test func kittyFlagsWinOverModifyOtherKeys() {
        #expect(encode(.functional(.enter), .shift, level: 2, flags: [.disambiguate]) == "\(esc)[13;2u")
    }

    // MARK: Host keys

    @Test func hostKeysUseModifyOtherKeys() {
        let (terminal, delegate) = TerminalTestHarness.makeTerminal()
        terminal.feed(text: "\(esc)[>4;2m")
        delegate.clearSentData()
        terminal.sendHostKey(key: "Enter", code: "Enter", modifiers: 1, eventType: 1, text: nil)
        #expect(delegate.sentData.flatMap { $0 } == Array("\(esc)[27;2;13~".utf8))
    }
}
