import SafariServices
import SwiftUI
import UniformTypeIdentifiers

// Shared Metal previews keep a single update path on both platforms.
@MainActor protocol RideViewport: UIViewRepresentable where UIViewType == RideSceneView, Coordinator == Void {
    func makeNSView(context: Context) -> RideSceneView
    func updateNSView(_ scene: RideSceneView, context: Context)
    static func dismantleNSView(_ scene: RideSceneView, coordinator: ())
}

extension RideViewport {
    func makeUIView(context: Context) -> RideSceneView { makeNSView(context: context) }
    func updateUIView(_ scene: RideSceneView, context: Context) { updateNSView(scene, context: context) }
    static func dismantleUIView(_ scene: RideSceneView, coordinator: ()) { dismantleNSView(scene, coordinator: ()) }
    static func dismantleNSView(_ scene: RideSceneView, coordinator: ()) {}
}

typealias NSImage = UIImage

extension Image {
    init(nsImage: UIImage) { self.init(uiImage: nsImage) }
}

extension UIImage {
    convenience init?(contentsOf url: URL) { self.init(contentsOfFile: url.path) }
}

@MainActor
enum iPadFiles {
    private static var presenter: UIViewController? {
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?.keyWindow
        var top = window?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }

    static func share(_ url: URL) {
        guard let presenter else { return }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = presenter.view
        let bounds = presenter.view.bounds
        sheet.popoverPresentationController?.sourceRect = CGRect(x: bounds.midX, y: bounds.maxY - 24, width: 1, height: 1)
        presenter.present(sheet, animated: true)
    }

    static func saveTemporaryCopy(_ file: URL, onSave: @escaping () -> Void) throws {
        guard let presenter else {
            try? FileManager.default.removeItem(at: file)
            throw CocoaError(.userCancelled)
        }
        let picker = Picker(forExporting: [file], asCopy: true)
        picker.receive = { urls in
            try? FileManager.default.removeItem(at: file)
            if !urls.isEmpty { onSave() }
        }
        picker.delegate = picker
        presenter.present(picker, animated: true)
    }

    static func pick(_ types: [UTType], multiple: Bool = false, receive: @escaping ([URL]) -> Void) {
        // Copies let async GPX parsing and tile imports finish after dismissal
        // without holding access to the user's external file provider.
        let picker = Picker(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = multiple
        picker.receive = { urls in if !urls.isEmpty { receive(urls) } }
        picker.delegate = picker
        presenter?.present(picker, animated: true)
    }

    private final class Picker: UIDocumentPickerViewController, UIDocumentPickerDelegate {
        var receive: (([URL]) -> Void)?
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            receive?(urls)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            receive?([])
        }
    }
}

extension iPadFiles {
    // Stay in the foreground while the existing loopback callback is listening.
    private static weak var authorization: SFSafariViewController?

    static func authorize(_ url: URL) -> Bool {
        guard let presenter, authorization == nil else { return false }
        let browser = SFSafariViewController(url: url)
        authorization = browser
        presenter.present(browser, animated: true)
        return true
    }

    static func closeAuthorization() {
        authorization?.dismiss(animated: true)
        authorization = nil
    }
}
