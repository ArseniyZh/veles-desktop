import Cocoa
import FlutterMacOS
import KeyboardShortcuts

/// Нативный редактор сочетания встроен в экран Flutter, отдельного окна нет.
@MainActor
final class DictationShortcutFactory: NSObject, FlutterPlatformViewFactory {
  private let onChange: () -> Void

  init(onChange: @escaping () -> Void) {
    self.onChange = onChange
    super.init()
  }

  nonisolated func create(withViewIdentifier viewId: Int64, arguments args: Any?) -> NSView {
    // Flutter вызывает фабрику на главном платформенном потоке; ObjC-протокол
    // не содержит этой аннотации. Проверяем границу явно вместо снятия изоляции UI.
    MainActor.assumeIsolated {
      let recorder = KeyboardShortcuts.RecorderCocoa(for: DictationPreferences.shortcut) {
        [onChange] _ in onChange()
      }
      recorder.appearance = NSAppearance(named: .darkAqua)
      return recorder
    }
  }
}
