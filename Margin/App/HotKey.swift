import AppKit
import Carbon.HIToolbox

struct HotKey: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32

    static let standard = HotKey(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey))

    init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Nil unless the event has Control or Command. Option or Shift alone would shadow ordinary typing.
    init?(event: NSEvent) {
        var modifiers = 0
        if event.modifierFlags.contains(.command) { modifiers |= cmdKey }
        if event.modifierFlags.contains(.control) { modifiers |= controlKey }
        if event.modifierFlags.contains(.option) { modifiers |= optionKey }
        if event.modifierFlags.contains(.shift) { modifiers |= shiftKey }
        guard modifiers & (cmdKey | controlKey) != 0 else { return nil }
        self.init(keyCode: UInt32(event.keyCode), modifiers: UInt32(modifiers))
    }

    var label: String {
        let symbols = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
        return symbols.filter { modifiers & UInt32($0.0) != 0 }.map(\.1).joined() + keyLabel
    }

    private var keyLabel: String {
        let named: [Int: String] = [
            kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_Escape: "⎋",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
            kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        ]
        return named[Int(keyCode)] ?? characterForCurrentLayout ?? "Key \(keyCode)"
    }

    private var characterForCurrentLayout: String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { bytes in
            UCKeyTranslate(
                bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress!, UInt16(keyCode), UInt16(kUCKeyActionDisplay),
                0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, 4, &length, &characters
            )
        }
        guard status == noErr, length > 0 else { return nil }
        return String(decoding: characters[..<length], as: UTF16.self).uppercased()
    }
}

/// Registers hotkeys with the system. Tests replace it to simulate collisions.
@MainActor
protocol HotKeyRegistrar: AnyObject {
    var onPress: (() -> Void)? { get set }
    /// Returns a token, or nil when the system refuses the combination.
    func register(_ hotKey: HotKey) -> Int?
    func unregister(_ token: Int)
}

@MainActor
final class CarbonHotKeyRegistrar: HotKeyRegistrar {
    var onPress: (() -> Void)?
    private var handler: EventHandlerRef?
    private var registered: [Int: EventHotKeyRef] = [:]
    private var nextToken = 1

    init() {
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetEventDispatcherTarget(),
            { _, _, context in
                guard let context else { return OSStatus(eventNotHandledErr) }
                MainActor.assumeIsolated {
                    Unmanaged<CarbonHotKeyRegistrar>.fromOpaque(context).takeUnretainedValue().onPress?()
                }
                return noErr
            },
            1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler
        )
    }

    func register(_ hotKey: HotKey) -> Int? {
        var reference: EventHotKeyRef?
        let id = EventHotKeyID(signature: OSType(0x4D52_474E), id: UInt32(nextToken)) // "MRGN"
        let status = RegisterEventHotKey(
            hotKey.keyCode, hotKey.modifiers, id, GetEventDispatcherTarget(), OptionBits(kEventHotKeyExclusive), &reference
        )
        guard status == noErr, let reference else { return nil }
        defer { nextToken += 1 }
        registered[nextToken] = reference
        return nextToken
    }

    func unregister(_ token: Int) {
        guard let reference = registered.removeValue(forKey: token) else { return }
        UnregisterEventHotKey(reference)
    }
}

@MainActor
final class HotKeyService {
    enum Failure: Error {
        case usedBySystem
        case refused

        var message: String {
            switch self {
            case .usedBySystem: "macOS already uses this shortcut, for example to switch keyboard layouts. Choose another one, "
                + "or turn it off in System Settings > Keyboard > Keyboard Shortcuts."
            case .refused: "Another app already uses this shortcut. Choose another one."
            }
        }
    }

    private(set) var current: HotKey?
    private(set) var failure: Failure?
    private var token: Int?
    private let registrar: any HotKeyRegistrar
    private let isUsedBySystem: @MainActor (HotKey) -> Bool

    init(
        registrar: any HotKeyRegistrar,
        isUsedBySystem: @escaping @MainActor (HotKey) -> Bool = HotKeyService.isSystemShortcut,
        onPress: @escaping () -> Void
    ) {
        self.registrar = registrar
        self.isUsedBySystem = isUsedBySystem
        registrar.onPress = onPress
    }

    /// Registers the new binding before it retires the old one, so a refusal leaves the old one working.
    func bind(_ hotKey: HotKey) throws(Failure) {
        if hotKey == current { return }
        do throws(Failure) {
            if isUsedBySystem(hotKey) { throw .usedBySystem }
            guard let newToken = registrar.register(hotKey) else { throw .refused }
            unbind()
            token = newToken
            current = hotKey
            failure = nil
        } catch {
            failure = error
            throw error
        }
    }

    func unbind() {
        if let token { registrar.unregister(token) }
        token = nil
        current = nil
        failure = nil
    }

    /// Compares with the enabled shortcuts in System Settings, such as Spotlight or switching input sources.
    static func isSystemShortcut(_ hotKey: HotKey) -> Bool {
        if switchesInputSource(hotKey), keyboardInputSourceCount < 2 { return false }
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr,
              let shortcuts = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        return shortcuts.contains { shortcut in
            shortcut[kHISymbolicHotKeyEnabled] as? Bool == true
                && shortcut[kHISymbolicHotKeyCode] as? Int == Int(hotKey.keyCode)
                && shortcut[kHISymbolicHotKeyModifiers] as? Int == Int(hotKey.modifiers)
        }
    }

    /// macOS assigns Control-Space and Control-Option-Space to input sources, but ignores them while there is only one.
    private static func switchesInputSource(_ hotKey: HotKey) -> Bool {
        hotKey.keyCode == UInt32(kVK_Space)
            && [UInt32(controlKey), UInt32(controlKey | optionKey)].contains(hotKey.modifiers)
    }

    private static var keyboardInputSourceCount: Int {
        let filter = [
            kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource as Any,
            kTISPropertyInputSourceIsSelectCapable: true,
        ] as CFDictionary
        return (TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource])?.count ?? 0
    }
}
