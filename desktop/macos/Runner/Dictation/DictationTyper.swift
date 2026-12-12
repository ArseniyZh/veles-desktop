import AppKit
import Carbon.HIToolbox

@MainActor
final class DictationTyper {
  private(set) var target: pid_t?
  private var generation = UUID()
  private static let keyIntervalNanoseconds: UInt64 = 5_000_000
  static var permitted: Bool { CGPreflightPostEventAccess() }
  static var secureInput: Bool { IsSecureEventInputEnabled() }

  func begin() throws {
    guard Self.permitted else { throw DictationFailure.inputPermission }
    guard !IsSecureEventInputEnabled() else { throw DictationFailure.secureInput }
    guard let application = NSWorkspace.shared.frontmostApplication,
      application.processIdentifier != ProcessInfo.processInfo.processIdentifier
    else { throw DictationFailure.targetChanged }
    target = application.processIdentifier
    generation = UUID()
  }

  func invalidate() {
    target = nil
    generation = UUID()
  }

  func type(_ text: String) async throws {
    let current = generation
    let modifiers: NSEvent.ModifierFlags = [.command, .control, .option, .shift]
    // Hotkey приходит на отпускании основной клавиши, но модификаторы ещё
    // могут быть зажаты. Их отпускание не должно превращать текст в команды.
    for character in text {
      let modifierDeadline = ProcessInfo.processInfo.systemUptime + 3
      while !NSEvent.modifierFlags.intersection(modifiers).isEmpty {
        try validate(current)
        guard ProcessInfo.processInfo.systemUptime < modifierDeadline else {
          throw DictationFailure.modifiersHeld
        }
        try await Task.sleep(nanoseconds: 20_000_000)
      }
      try validate(current)
      let units = Array(String(character).utf16)
      for down in [true, false] {
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down) else {
          throw DictationFailure.engine
        }
        event.flags = []
        units.withUnsafeBufferPointer {
          event.keyboardSetUnicodeString(stringLength: $0.count, unicodeString: $0.baseAddress)
        }
        event.post(tap: .cgSessionEventTap)
      }
      // WindowServer может отбрасывать слишком плотную очередь синтетических
      // клавиш. Пауза проверена на реальном поле, а не только на создании CGEvent.
      try await Task.sleep(nanoseconds: Self.keyIntervalNanoseconds)
    }
  }

  private func validate(_ current: UUID) throws {
    try Task.checkCancellation()
    guard generation == current, let target,
      NSWorkspace.shared.frontmostApplication?.processIdentifier == target
    else { throw DictationFailure.targetChanged }
    guard Self.permitted else { throw DictationFailure.inputPermission }
    guard !IsSecureEventInputEnabled() else { throw DictationFailure.secureInput }
  }
}
