import UIKit
import UniformTypeIdentifiers

/// Presents the system document picker modally from the top view controller.
///
/// Copy mode on purpose: in open-in-place mode iOS has to grant the app a
/// sandbox extension for the picked file, and for re-signed (sideloaded) apps
/// that grant can fail silently, so tapping a file does nothing. In copy mode
/// iOS copies the file into the app's own container first and no grant is
/// needed.
@MainActor
enum FilePicker {
    private static var delegate: Delegate?

    static func present(onPick: @escaping (URL) -> Void) {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        picker.modalPresentationStyle = .formSheet

        let delegate = Delegate { url in
            FilePicker.delegate = nil
            if let url { onPick(url) }
        }
        FilePicker.delegate = delegate
        picker.delegate = delegate

        topViewController()?.present(picker, animated: true)
    }

    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
            ?? scene?.windows.first?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }

    private final class Delegate: NSObject, UIDocumentPickerDelegate {
        let finish: (URL?) -> Void
        init(finish: @escaping (URL?) -> Void) { self.finish = finish }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            finish(urls.first)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            finish(nil)
        }
    }
}
