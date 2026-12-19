import SwiftUI
import UIKit

// MARK: - Shared workspace guard state (unsaved result + active export)

/// Coordinates close-guard state between a tool workspace, ResultReviewCard, and ToolWorkspaceSheet.
@MainActor
final class WorkspaceSession: ObservableObject {
    @Published var hasUnsavedResult = false
    @Published var canSaveToPhotos = false
    @Published var isExporting = false
    @Published var outputs: [URL] = []

    var onDiscard: (() -> Void)?
    var onCancelExport: (() -> Void)?
    var onChainToTool: ((ToolKind, [URL]) -> Void)?

    var shouldBlockDismiss: Bool {
        hasUnsavedResult || isExporting
    }

    func registerResult(outputs: [URL], canSaveToPhotos: Bool, onDiscard: (() -> Void)?) {
        self.outputs = outputs
        self.canSaveToPhotos = canSaveToPhotos
        self.onDiscard = onDiscard
        self.hasUnsavedResult = !outputs.isEmpty
    }

    func markResultHandled() {
        hasUnsavedResult = false
    }

    func clearResult() {
        hasUnsavedResult = false
        canSaveToPhotos = false
        outputs = []
        onDiscard = nil
    }

    func beginExport(cancel: @escaping () -> Void) {
        isExporting = true
        onCancelExport = cancel
    }

    func endExport() {
        isExporting = false
        onCancelExport = nil
    }

    func cancelRunningExport() {
        onCancelExport?()
        endExport()
    }

    func discardOutputs() {
        if let onDiscard {
            onDiscard()
        } else {
            for u in outputs { try? FileManager.default.removeItem(at: u) }
        }
        clearResult()
    }
}

// MARK: - Interactive sheet swipe-down interceptor

/// Observes swipe-down dismiss attempts when `.interactiveDismissDisabled(true)` is active.
struct SheetDismissAttemptObserver: UIViewControllerRepresentable {
    var onAttemptDismiss: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onAttemptDismiss: onAttemptDismiss)
    }

    func makeUIViewController(context: Context) -> ObserverViewController {
        let vc = ObserverViewController()
        vc.coordinator = context.coordinator
        return vc
    }

    func updateUIViewController(_ uiViewController: ObserverViewController, context: Context) {
        context.coordinator.onAttemptDismiss = onAttemptDismiss
        uiViewController.attachIfNeeded()
    }

    final class ObserverViewController: UIViewController {
        weak var coordinator: Coordinator?

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            attachIfNeeded()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            attachIfNeeded()
        }

        func attachIfNeeded() {
            // Walk up to the presented hosting controller whose presentationController manages the sheet.
            var current: UIViewController? = self
            while let parent = current?.parent {
                current = parent
            }
            guard let pc = current?.presentationController, let coordinator else { return }
            if pc.delegate !== coordinator {
                coordinator.originalDelegate = pc.delegate
                pc.delegate = coordinator
            }
        }
    }

    final class Coordinator: NSObject, UIAdaptivePresentationControllerDelegate {
        var onAttemptDismiss: () -> Void
        weak var originalDelegate: UIAdaptivePresentationControllerDelegate?

        init(onAttemptDismiss: @escaping () -> Void) {
            self.onAttemptDismiss = onAttemptDismiss
        }

        func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
            onAttemptDismiss()
            originalDelegate?.presentationControllerDidAttemptToDismiss?(presentationController)
        }

        func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
            originalDelegate?.presentationControllerShouldDismiss?(presentationController) ?? true
        }

        func presentationControllerWillDismiss(_ presentationController: UIPresentationController) {
            originalDelegate?.presentationControllerWillDismiss?(presentationController)
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            originalDelegate?.presentationControllerDidDismiss?(presentationController)
        }
    }
}
