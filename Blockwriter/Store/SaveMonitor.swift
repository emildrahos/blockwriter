import AppKit
import OSLog
import SwiftUI

/// Whether the document's file is up to date (shown in the footer).
enum SaveStatus: Equatable {
    case unknown
    /// A new document without a file yet (macOS keeps an autosaved copy until ⌘S).
    case notSavedYet
    case unsaved
    case saving
    case saved(Date)
    /// The last attempt failed (reason attached); retried until it works.
    case failed(String)
    case readOnly
}

/// Autosave (SPEC §11): once a second, looks at the window's `NSDocument` (SwiftUI's
/// `Document` is still backed by one). With unsaved changes and a pause in editing of
/// `idleDelay`, it saves the file in place. It also publishes the save status.
@MainActor
final class SaveMonitor {
    static let idleDelay: TimeInterval = 2

    weak var document: NSDocument?
    private weak var store: DocumentStore?
    private var isSaving = false
    /// After a failed save, wait before trying again.
    private var retryAfter = Date.distantPast
    /// Why the last save failed, until one succeeds.
    private var failure: String?
    static let retryDelay: TimeInterval = 10
    private var lastSaved: Date?
    private var timer: Timer?

    init(store: DocumentStore) {
        self.store = store
    }

    func start(document: NSDocument?) {
        self.document = document
        Logger(subsystem: "com.emildrahos.blockwriter", category: "autosave").notice(
            "monitoring \(document.map { String(describing: type(of: $0)) } ?? "no document", privacy: .public), in place \(document.map { type(of: $0).autosavesInPlace } ?? false, privacy: .public)")
        lastSaved = document?.fileModificationDate
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick(now: Date()) }
        }
        tick(now: Date())
    }

    func registerForClaude(_ document: NSDocument) {
        if let store { ClaudeAccess.shared.register(store, document: document) }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func tick(now: Date) {
        guard let store else { return }
        let status = status(now: now)
        if store.saveStatus != status { store.saveStatus = status }
    }

    private func status(now: Date) -> SaveStatus {
        guard let document, let store else { return .unknown }
        if store.isReadOnly { return .readOnly }
        guard document.fileURL != nil else { return .notSavedYet }
        if isSaving { return failure.map(SaveStatus.failed) ?? .saving }
        guard document.isDocumentEdited else {
            failure = nil                                           // saved or reverted by other means (⌘S)
            if let date = document.fileModificationDate, lastSaved.map({ date > $0 }) ?? true { lastSaved = date }
            return lastSaved.map(SaveStatus.saved) ?? .unknown
        }
        if now.timeIntervalSince(store.lastChangeAt) >= Self.idleDelay && now >= retryAfter {
            save(now: now)
            if isSaving { return failure.map(SaveStatus.failed) ?? .saving }
            // Finished at once: report the result (a failure is retried after `retryDelay`).
            if !document.isDocumentEdited, let lastSaved { return .saved(lastSaved) }
        }
        return failure.map(SaveStatus.failed) ?? .unsaved
    }

    private func save(now: Date) {
        guard let document, let url = document.fileURL, let type = document.fileType else { return }
        isSaving = true
        let finish: (Error?) -> Void = { [weak self] error in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isSaving = false
                if let error {
                    self.failure = error.localizedDescription
                    self.retryAfter = now.addingTimeInterval(Self.retryDelay)
                } else {
                    self.failure = nil
                    self.lastSaved = Date()
                }
                self.tick(now: Date())
            }
        }
        // A real save (like ⌘S), not an autosave: an autosave writes the file too, but macOS
        // keeps "Edited" in the title until the next explicit save, contradicting the footer.
        document.save(to: url, ofType: type, for: .saveOperation) { finish($0) }
    }
}

/// Finds the window's `NSDocument` and runs a `SaveMonitor` for it.

struct SaveMonitorView: NSViewRepresentable {
    let store: DocumentStore

    func makeNSView(context: Context) -> Probe { Probe(monitor: SaveMonitor(store: store)) }

    func updateNSView(_ view: Probe, context: Context) {}

    final class Probe: NSView {
        let monitor: SaveMonitor

        init(monitor: SaveMonitor) {
            self.monitor = monitor
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { monitor.stop(); return }
            // The document controller is attached just after the content.
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window else { return }
                let document = window.windowController?.document as? NSDocument
                self.monitor.start(document: document)
                if let document { self.monitor.registerForClaude(document) }
            }
        }
    }
}
