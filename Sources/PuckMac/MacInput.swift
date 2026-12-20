import AppKit
import CoreGraphics

/// Turns Puck events into pointer and key presses on this Mac.
final class MacInput {
    private var heldButtons: Set<String> = []
    private var heldKeys: Set<String> = []

    func move(dx: Int, dy: Int) {
        guard dx != 0 || dy != 0 else { return }
        guard var point = CGEvent(source: nil)?.location else { return }
        let previous = point
        point.x += CGFloat(dx)
        point.y += CGFloat(dy)
        // A posted mouse-move is ignored when this copy of Puck is not yet trusted.
        // Warping still places the pointer. The event is posted as well so a trusted
        // Puck also wakes the app under the cursor.
        CGAssociateMouseAndMouseCursorPosition(0)
        CGWarpMouseCursorPosition(point)
        CGAssociateMouseAndMouseCursorPosition(1)
        let kind: CGEventType
        if heldButtons.contains("left") {
            kind = .leftMouseDragged
        } else if heldButtons.contains("right") {
            kind = .rightMouseDragged
        } else if heldButtons.contains("middle") {
            kind = .otherMouseDragged
        } else {
            kind = .mouseMoved
        }
        postMouse(kind, button: mouseButton(for: dragButton), at: point, delta: CGPoint(x: point.x - previous.x, y: point.y - previous.y))
    }

    func button(_ name: String, down: Bool) {
        let button = mouseButton(for: name)
        let kind: CGEventType
        switch name {
        case "right":
            kind = down ? .rightMouseDown : .rightMouseUp
        case "middle":
            kind = down ? .otherMouseDown : .otherMouseUp
        default:
            kind = down ? .leftMouseDown : .leftMouseUp
        }
        if down {
            guard heldButtons.insert(name).inserted else { return }
        } else {
            guard heldButtons.remove(name) != nil else { return }
        }
        let point = CGEvent(source: nil)?.location ?? .zero
        postMouse(kind, button: button, at: point)
    }

    func click(_ name: String) {
        button(name, down: true)
        button(name, down: false)
    }

    func key(_ name: String, down: Bool) {
        if let media = mediaKeys[name] {
            if down {
                guard heldKeys.insert(name).inserted else { return }
                postMedia(media, down: true)
            } else {
                guard heldKeys.remove(name) != nil else { return }
                postMedia(media, down: false)
            }
            return
        }
        guard let code = keyCodes[name] else { return }
        if down {
            guard heldKeys.insert(name).inserted else { return }
        } else {
            guard heldKeys.remove(name) != nil else { return }
        }
        postKey(code, down: down)
    }

    func type(_ text: String) {
        guard !text.isEmpty else { return }
        if heldKeys.contains("ctrl") || heldKeys.contains("alt") || heldKeys.contains("super") {
            for character in text {
                if let code = ansiKey(character) {
                    postKey(code, down: true, extraShift: character.isUppercase)
                    postKey(code, down: false, extraShift: character.isUppercase)
                } else {
                    postUnicode(String(character))
                }
            }
            return
        }
        postUnicode(text)
    }

    func scroll(dx: Int, dy: Int) {
        guard dx != 0 || dy != 0 else { return }
        // Positive dy is up, matching the phone. Quartz line deltas use the same sign.
        let event = CGEvent(
            scrollWheelEvent2Source: nil,
            units: .line,
            wheelCount: 2,
            wheel1: Int32(dy),
            wheel2: Int32(dx),
            wheel3: 0
        )
        event?.post(tap: .cghidEventTap)
    }

    func releaseAll() {
        for name in Array(heldButtons) {
            button(name, down: false)
        }
        for name in Array(heldKeys) {
            key(name, down: false)
        }
    }

    private var dragButton: String {
        if heldButtons.contains("right") { return "right" }
        if heldButtons.contains("middle") { return "middle" }
        return "left"
    }

    private func mouseButton(for name: String) -> CGMouseButton {
        switch name {
        case "right": return .right
        case "middle": return .center
        default: return .left
        }
    }

    private func postMouse(_ type: CGEventType, button: CGMouseButton, at point: CGPoint, delta: CGPoint = .zero) {
        let source = CGEventSource(stateID: .hidSystemState)
        let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button)
        if type == .mouseMoved || type == .leftMouseDragged || type == .rightMouseDragged || type == .otherMouseDragged {
            event?.setIntegerValueField(.mouseEventDeltaX, value: Int64(delta.x))
            event?.setIntegerValueField(.mouseEventDeltaY, value: Int64(delta.y))
        }
        event?.post(tap: .cghidEventTap)
    }

    private func postKey(_ code: CGKeyCode, down: Bool, extraShift: Bool = false) {
        let source = CGEventSource(stateID: .hidSystemState)
        let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
        event?.flags = modifierFlags(extraShift: extraShift)
        event?.post(tap: .cghidEventTap)
    }

    private func modifierFlags(extraShift: Bool) -> CGEventFlags {
        var flags: CGEventFlags = []
        if heldKeys.contains("ctrl") { flags.insert(.maskControl) }
        if heldKeys.contains("alt") { flags.insert(.maskAlternate) }
        if heldKeys.contains("shift") || extraShift { flags.insert(.maskShift) }
        if heldKeys.contains("super") { flags.insert(.maskCommand) }
        return flags
    }

    private func postUnicode(_ text: String) {
        let chars = Array(text.utf16)
        guard !chars.isEmpty else { return }
        chars.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true)
            down?.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: base)
            down?.flags = modifierFlags(extraShift: false)
            down?.post(tap: .cghidEventTap)
            let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false)
            up?.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: base)
            up?.flags = modifierFlags(extraShift: false)
            up?.post(tap: .cghidEventTap)
        }
    }

    private func postMedia(_ key: Int32, down: Bool) {
        let flag: Int = down ? 0x0A00 : 0x0B00
        let data1 = (Int(key) << 16) | flag
        guard let event = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(flag)),
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 8,
            data1: data1,
            data2: -1
        ) else { return }
        event.cgEvent?.post(tap: .cgSessionEventTap)
    }

    private func ansiKey(_ character: Character) -> CGKeyCode? {
        let letter = Character(character.lowercased())
        return ansi[letter]
    }

    private let keyCodes: [String: CGKeyCode] = [
        "left": 123,
        "right": 124,
        "down": 125,
        "up": 126,
        "escape": 53,
        "return": 36,
        "space": 49,
        "backspace": 51,
        "tab": 48,
        "delete": 117,
        "ctrl": 59,
        "alt": 58,
        "shift": 56,
        "super": 55,
        "fullscreen": 3
    ]

    /// NX_KEYTYPE values. Play is 16, sound up is 0, sound down is 1, mute is 7.
    private let mediaKeys: [String: Int32] = [
        "pause": 16,
        "volumeup": 0,
        "volumedown": 1,
        "mute": 7
    ]

    private let ansi: [Character: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26,
        "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35,
        "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45,
        "m": 46, ".": 47, "`": 50
    ]
}
