//
//  ModifyOtherKeys.swift
//  SwiftTerm
//
//  xterm's modifyOtherKeys: an application asks for keys whose modifiers the
//  legacy encoding loses (Shift+Enter, Control+Enter, Alt+Tab, Control+1)
//  to be sent as escape sequences that keep them. tmux asks the outer
//  terminal for it (`CSI > 4 ; 2 m`) when its `extended-keys` option is on,
//  and passes the keys on to the programs in its panes that asked for them.
//
//  The sequences are those of XTerm Control Sequences (ctlseqs, patch #411):
//
//      CSI > Pp ; Pv m   XTMODKEYS, set (or with no Pv, reset) a resource
//      CSI ? Pp m        XTQMODKEYS, query a resource
//      CSI > Ps n        disable a resource
//      CSI > Pp ; Pv f   XTFMTKEYS, set (or with no Pv, reset) a format
//
//  Only Pp = 4 (modifyOtherKeys, formatOtherKeys) is kept; the cursor,
//  function and keypad keys already carry their modifiers. Which keys a
//  level encodes follows xterm's input.c (ModifyOtherKeys and
//  allowedCharModifiers). The kitty keyboard protocol wins when an
//  application enabled both.
//
//  The handlers are in their own file for the reason TerminalRarePaths.swift
//  gives: code added to Terminal.swift moves its hot command handlers.
//

/// The XTMODKEYS / XTFMTKEYS resource number of modifyOtherKeys and formatOtherKeys.
private let otherKeysResource = 4
/// The highest modifyOtherKeys level xterm defines. Value 5 is reserved.
private let highestOtherKeysLevel = 3
/// The highest formatOtherKeys value xterm defines.
private let highestOtherKeysFormat = 1

extension Terminal {
    /// The modifyOtherKeys level the application set with XTMODKEYS
    /// (`CSI > 4 ; Pv m`): 0 off, 1 or 2 (3 encodes like 2). A full reset
    /// (RIS) sets it back to 0.
    public var modifyOtherKeys: Int { cold.modifyOtherKeys }

    /// The formatOtherKeys value the application set with XTFMTKEYS
    /// (`CSI > 4 ; Pv f`): 0 sends `CSI 27 ; m ; k ~`, 1 sends `CSI k ; m u`.
    public var formatOtherKeys: Int { cold.formatOtherKeys }

    /// The value of the second parameter, or nil when there is none or it
    /// is a subparameter (`CSI > 4 : 1 m`). `colonMask` is the parser's: bit
    /// 0 is set when a colon follows the first parameter.
    private func resourceValue(_ pars: CsiParameters, colonMask: UInt64) -> Int? {
        guard pars.count > 1, colonMask & 1 == 0 else {
            return nil
        }
        return pars[1]
    }

    /// `CSI > Pp ; Pv m` (XTMODKEYS). Without parameters, or with Pp alone,
    /// the resource goes back to its initial value. The parser reports
    /// `CSI > m` as one zero, so `CSI > 0 m` resets modifyOtherKeys too.
    @inline(never)
    func cmdSetKeyModifierOptions(_ pars: CsiParameters, colonMask: UInt64) {
        let resource = pars.first ?? 0
        if pars.count <= 1 && resource == 0 {
            cold.modifyOtherKeys = 0
            return
        }
        guard resource == otherKeysResource else {
            return
        }
        guard let value = resourceValue(pars, colonMask: colonMask) else {
            cold.modifyOtherKeys = 0
            return
        }
        if (0...highestOtherKeysLevel).contains(value) {
            cold.modifyOtherKeys = value
        }
    }

    /// `CSI ? Pp m` (XTQMODKEYS): answers `CSI > 4 ; Pv m`, which restores
    /// the state when it is sent back.
    @inline(never)
    func cmdQueryKeyModifierOptions(_ pars: CsiParameters) {
        guard pars.first == otherKeysResource else {
            return
        }
        sendResponse(cc.CSI, ">\(otherKeysResource);\(cold.modifyOtherKeys)m")
    }

    /// `CSI > Ps n`: xterm gives the resource the value -1, which encodes
    /// like 0 for modifyOtherKeys.
    @inline(never)
    func cmdDisableKeyModifierOptions(_ pars: CsiParameters) {
        if pars.first == otherKeysResource {
            cold.modifyOtherKeys = 0
        }
    }

    /// `CSI > Pp ; Pv f` (XTFMTKEYS).
    @inline(never)
    func cmdSetKeyFormatOptions(_ pars: CsiParameters, colonMask: UInt64) {
        let resource = pars.first ?? 0
        if pars.count <= 1 && resource == 0 {
            cold.formatOtherKeys = 0
            return
        }
        guard resource == otherKeysResource else {
            return
        }
        guard let value = resourceValue(pars, colonMask: colonMask) else {
            cold.formatOtherKeys = 0
            return
        }
        if (0...highestOtherKeysFormat).contains(value) {
            cold.formatOtherKeys = value
        }
    }
}

extension KittyKeyboardEncoder {
    /// The xterm modifier parameter: 1 plus Shift 1, Alt 2, Control 4. The
    /// kitty bits have the same values.
    private static let otherKeysModifiers: KittyKeyboardModifiers = [.shift, .alt, .ctrl]

    /// An ordinary key, as xterm's ModifyOtherKeys tells them apart.
    private enum OtherKey {
        case enter, tab, escape
        /// The Backspace key as xterm's backarrow toggle leaves it: BS, or
        /// DEL (`delete`) with Control taken out of the modifiers.
        case backspace, delete
        /// A key that types a character; the value is the character with
        /// Shift applied (xterm reports the key symbol, which includes Shift).
        case character(UInt32)
    }

    /// The modifyOtherKeys sequence of `event`, or nil when it does not
    /// apply: the kitty protocol is on, modifyOtherKeys is off, the key is
    /// not an ordinary key, or the level keeps its legacy encoding.
    func modifyOtherKeysSequence(for event: KittyKeyEvent) -> [UInt8]? {
        guard flags.isEmpty, modifyOtherKeys > 0,
              event.eventType != .release, !event.composing,
              var key = otherKey(for: event) else {
            return nil
        }
        var modifiers = event.modifiers.intersection(Self.otherKeysModifiers)
        guard !modifiers.isEmpty else {
            return nil
        }
        // xterm's IsBackarrowToggle: Backspace sends DEL when DECBKM is off,
        // and Control turns that around; a key sent as DEL drops Control.
        if case .backspace = key, !backspaceSendsControlH != modifiers.contains(.ctrl) {
            key = .delete
            modifiers.remove(.ctrl)
        }
        guard modifyOtherKeysApplies(to: key, modifiers: modifiers) else {
            return nil
        }
        let code = keyCode(for: key)
        let parameter = modifiers.rawValue + 1
        var bytes: [UInt8] = [ControlCodes.ESC, 0x5b]
        if formatOtherKeys == 1 {
            bytes.append(contentsOf: "\(code);\(parameter)u".utf8)
        } else {
            bytes.append(contentsOf: "27;\(parameter);\(code)~".utf8)
        }
        return bytes
    }

    private func otherKey(for event: KittyKeyEvent) -> OtherKey? {
        switch event.key {
        case .functional(.enter): return .enter
        case .functional(.tab): return .tab
        case .functional(.escape): return .escape
        case .functional(.backspace): return .backspace
        case .functional, .none: return nil
        case .unicode(let codepoint):
            if event.modifiers.contains(.shift), let shifted = event.shiftedKey {
                return .character(shifted.value)
            }
            return .character(codepoint)
        }
    }

    private func keyCode(for key: OtherKey) -> UInt32 {
        switch key {
        case .enter: return UInt32(ControlCodes.CR)
        case .tab: return UInt32(ControlCodes.HT)
        case .escape: return UInt32(ControlCodes.ESC)
        case .backspace: return UInt32(ControlCodes.BS)
        case .delete: return UInt32(ControlCodes.DEL)
        case .character(let value): return value
        }
    }

    /// xterm's `IsControlInput`: Control turns the key into a C0 control.
    private func isControlInput(_ value: UInt32) -> Bool {
        (0x40...0x7f).contains(value)
    }

    /// xterm's `IsControlAlias`: the key, with the modifiers held, types a
    /// control character (Control+Space and Control+2 type NUL).
    private func isControlAlias(_ value: UInt32, modifiers: KittyKeyboardModifiers) -> Bool {
        guard modifiers.contains(.ctrl), let scalar = UnicodeScalar(value),
              let mapped = legacyControlMapping(for: scalar) else {
            return false
        }
        return mapped < ControlCodes.SP || mapped == ControlCodes.DEL
    }

    private func modifyOtherKeysApplies(to key: OtherKey, modifiers: KittyKeyboardModifiers) -> Bool {
        if modifyOtherKeys == 1 {
            return levelOneApplies(to: key, modifiers: modifiers)
        }
        return levelTwoApplies(to: key, modifiers: modifiers)
    }

    /// Level 1 leaves the keys that already carry a modifier alone: Shift on
    /// a printable key or on Tab (CSI Z), Control on a letter or on a key
    /// that types a control character, Backspace.
    private func levelOneApplies(to key: OtherKey, modifiers: KittyKeyboardModifiers) -> Bool {
        switch key {
        case .backspace, .delete:
            return false
        case .enter:
            return true
        case .tab:
            return modifiers != .shift
        case .escape:
            return modifiers != .shift && !modifiers.subtracting(.ctrl).isEmpty
        case .character(let value):
            if isControlInput(value) {
                return modifiers != .ctrl && modifiers != .shift
            }
            if isControlAlias(value, modifiers: modifiers) {
                return modifiers != .shift && !modifiers.subtracting(.ctrl).isEmpty
            }
            // A printable key is already associated with Shift.
            let counted = modifiers.contains(.ctrl) ? modifiers : modifiers.subtracting(.shift)
            return !counted.isEmpty
        }
    }

    /// Level 2 applies every modifier. Control alone on Backspace stays BS,
    /// and Shift alone on a key that is not a letter or a space types the
    /// shifted character.
    private func levelTwoApplies(to key: OtherKey, modifiers: KittyKeyboardModifiers) -> Bool {
        switch key {
        case .backspace:
            return !modifiers.subtracting(.ctrl).isEmpty
        case .delete:
            return !modifiers.isEmpty
        case .enter, .tab, .escape:
            return true
        case .character(let value):
            if isControlInput(value) {
                return true
            }
            if modifiers == .shift && value == UInt32(ControlCodes.SP) {
                return true
            }
            return !modifiers.subtracting(.shift).isEmpty
        }
    }
}
