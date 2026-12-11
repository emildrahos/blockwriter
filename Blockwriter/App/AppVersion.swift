import AppKit

/// The app's version, from Info.plist (set by the Makefile, SPEC §11):
/// "1.0 (61)" = version 1.0, build 61 (the commit count), plus the commit it was built from.
enum AppVersion {
    static func value(_ key: String, in info: [String: Any]? = Bundle.main.infoDictionary) -> String {
        info?[key] as? String ?? "?"
    }

    static var version: String { value("CFBundleShortVersionString") }
    static var build: String { value("CFBundleVersion") }
    static var commit: String { value("BlockwriterCommit") }

    /// "Version 1.0 (61) · commit 969cf7f"
    static func summary(info: [String: Any]? = Bundle.main.infoDictionary) -> String {
        "Version \(value("CFBundleShortVersionString", in: info)) (\(value("CFBundleVersion", in: info))) · commit \(value("BlockwriterCommit", in: info))"
    }

    static func showAboutPanel() {
        let credits = NSAttributedString(
            string: "Commit \(commit)",
            attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                         .foregroundColor: NSColor.secondaryLabelColor])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
        NSApp.activate()
    }
}
