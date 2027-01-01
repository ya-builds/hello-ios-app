import Foundation

/// The one overall diagnostic-recording switch. The app
/// process reads the setting itself; the widget extension
/// reads the App Group copy the app mirrors whenever the
/// switch is changed, reset or restored, because the
/// extension cannot see the app's own defaults. A missing
/// copy means the initial value, on, matching an install
/// that has never touched the switch.
/// The one diagnostic-log line cap, shared by the
/// site / saved-page log and the background log so
/// the two never drift apart again.
enum DiagnosticLogLimit {
    static let maxLines = 200
}

enum DiagnosticRecordingStore {
    static var isEnabled: Bool {
        if Bundle.main.bundleURL.pathExtension != "appex" {
            return AppSettings.bool(.diagnosticEnabled)
        }
        guard let shared = PhoneWidgetAppGroup.defaults,
              shared.object(
                forKey: AppSettings.key(.diagnosticEnabled))
                != nil else {
            return AppSettings.defaultBool(.diagnosticEnabled)
        }
        return shared.bool(
            forKey: AppSettings.key(.diagnosticEnabled))
    }

    /// Mirrors the app-process value into the App Group for
    /// the widget extension. Called when the switch is
    /// changed, reset or restored; nothing is recorded or
    /// deleted by mirroring.
    static func mirrorCurrentValue() {
        guard Bundle.main.bundleURL.pathExtension != "appex",
              let shared = PhoneWidgetAppGroup.defaults
        else { return }
        shared.set(
            AppSettings.bool(.diagnosticEnabled),
            forKey: AppSettings.key(.diagnosticEnabled))
        shared.synchronize()
    }
}
