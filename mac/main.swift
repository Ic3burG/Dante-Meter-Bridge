// Dante Meter Bridge for macOS: runs the bundled Node.js bridge in the
// background and shows its web page in a window. Quitting stops the bridge.

import AppKit
import WebKit

let appName = "Dante Meter Bridge"

final class AppDelegate: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    private var window: NSWindow!
    private var webView: WKWebView!
    private var bridge: Process?
    private var bridgeInput: Pipe?      // held open; see parent-watch.js
    private var output = ""
    private var pageURL: URL?
    private var quitting = false
    private var activity: NSObjectProtocol?

    private let dataFolder = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(appName, isDirectory: true)

    // MARK: App lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Without this, macOS may throttle the bridge while the window is hidden.
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Receiving Dante meters")
        buildMenu()
        buildWindow()
        startBridge()
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        quitting = true
        guard let bridge, bridge.isRunning else { return .terminateNow }
        bridge.terminate() // SIGTERM: the bridge tells devices to stop streaming
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            if bridge.isRunning { kill(bridge.processIdentifier, SIGKILL) }
        }
        return .terminateLater // bridgeExited() replies
    }

    // MARK: Bridge process

    private func startBridge() {
        output = ""
        let resources = Bundle.main.resourceURL!
        let server = resources.appendingPathComponent("bridge/server.js").path
        let watcher = resources.appendingPathComponent("parent-watch.js").path
        var arguments = ["--require", watcher, server,
                         "--log-dir", dataFolder.appendingPathComponent("logs").path]
        let config = dataFolder.appendingPathComponent("dante-meter.config.json").path
        if FileManager.default.fileExists(atPath: config) { arguments += ["--config", config] }

        var environment = ProcessInfo.processInfo.environment
        environment["DANTE_CUSTOM_LAYOUT"] = dataFolder.appendingPathComponent("custom-layout.json").path
        environment["DANTE_PREFERENCES"] = dataFolder.appendingPathComponent("preferences.json").path

        let process = Process()
        process.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/node")
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = dataFolder

        let input = Pipe(), out = Pipe()
        process.standardInput = input
        process.standardOutput = out
        process.standardError = out

        do {
            try FileManager.default.createDirectory(at: dataFolder, withIntermediateDirectories: true)
            let logFile = dataFolder.appendingPathComponent("bridge.log")
            try Data().write(to: logFile) // this run only
            let log = try FileHandle(forWritingTo: logFile)

            // Read to end of file before reporting the exit, so the error is complete.
            out.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    try? log.close()
                    process.waitUntilExit()
                    DispatchQueue.main.async { self?.bridgeExited(process) }
                    return
                }
                try? log.write(contentsOf: data)
                let text = String(decoding: data, as: UTF8.self)
                DispatchQueue.main.async { self?.received(text) }
            }
            try process.run()
            bridge = process
            bridgeInput = input
        } catch {
            fail("The meter bridge could not be started.", error.localizedDescription)
        }
    }

    private func received(_ text: String) {
        output = String((output + text).suffix(8000))
        if pageURL == nil, let address = firstMatch(#"Local:\s+(http://localhost:\d+)\s"#), let url = URL(string: address) {
            show(url)
        }
    }

    private func bridgeExited(_ process: Process) {
        guard process === bridge else { return }
        bridge = nil
        if quitting {
            NSApp.reply(toApplicationShouldTerminate: true)
            return
        }
        let wasShowing = pageURL != nil
        pageURL = nil
        if !wasShowing, let port = firstMatch(#"Port (\d+) is already in use"#) {
            useExistingBridge(port: port)
        } else {
            fail(wasShowing ? "The meter bridge stopped unexpectedly." : "The meter bridge could not be started.",
                 lastOutput())
        }
    }

    /// Something else has the port. Show it if it is a meter bridge (started
    /// from Terminal, for example); that one keeps running when the app quits.
    private func useExistingBridge(port: String) {
        let base = URL(string: "http://localhost:\(port)")!
        var request = URLRequest(url: base.appendingPathComponent("api/status"))
        request.timeoutInterval = 5
        URLSession.shared.dataTask(with: request) { data, _, _ in
            let status = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            DispatchQueue.main.async {
                if status?["boundIp"] != nil, status?["deviceCount"] != nil {
                    self.window.subtitle = "Using a bridge that was already running"
                    self.show(base)
                } else {
                    self.fail("Port \(port) is being used by another app.",
                              "Quit that app and try again, or set a different \"port\" in dante-meter.config.json in the data folder.")
                }
            }
        }.resume()
    }

    private func show(_ url: URL) {
        pageURL = url
        webView.load(URLRequest(url: url))
    }

    private func fail(_ message: String, _ details: String) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = message
        alert.informativeText = details
        alert.addButton(withTitle: "Try Again")
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Show Data Folder")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            window.subtitle = ""
            startBridge()
        case .alertThirdButtonReturn:
            showDataFolder()
            NSApp.terminate(nil)
        default:
            NSApp.terminate(nil)
        }
    }

    private func lastOutput() -> String {
        output.split(separator: "\n").suffix(6).joined(separator: "\n")
    }

    private func firstMatch(_ pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: output, range: NSRange(output.startIndex..., in: output)),
              let range = Range(match.range(at: 1), in: output) else { return nil }
        return String(output[range])
    }

    // MARK: Window and menus

    private func buildWindow() {
        let configuration = WKWebViewConfiguration()
        configuration.preferences.isElementFullscreenEnabled = true
        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.underPageBackgroundColor = NSColor(red: 0.043, green: 0.051, blue: 0.067, alpha: 1)

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = appName
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 480, height: 360)
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = webView.underPageBackgroundColor
        window.collectionBehavior = .fullScreenPrimary
        window.contentView = webView
        window.center()
        window.setFrameAutosaveName("Main")
        window.makeKeyAndOrderFront(nil)
    }

    private func buildMenu() {
        let bar = NSMenu()
        func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let holder = NSMenuItem(), menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            holder.submenu = menu
            bar.addItem(holder)
            return menu
        }
        func item(_ title: String, _ action: Selector, _ key: String = "", _ flags: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = flags
            return item
        }
        _ = menu(appName, [
            item("About \(appName)", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            item("Hide \(appName)", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            item("Quit \(appName)", #selector(NSApplication.terminate(_:)), "q")
        ])
        _ = menu("File", [
            item("Open in Browser", #selector(openInBrowser), "b", [.command, .shift]),
            item("Show Data Folder", #selector(showDataFolder)),
            .separator(),
            item("Close Window", #selector(NSWindow.performClose(_:)), "w")
        ])
        _ = menu("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a")
        ])
        _ = menu("View", [
            item("Reload", #selector(reloadPage), "r"),
            .separator(),
            item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])
        ])
        NSApp.windowsMenu = menu("Window", [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Zoom", #selector(NSWindow.performZoom(_:)))
        ])
        NSApp.mainMenu = bar
    }

    @objc private func openInBrowser() { if let pageURL { NSWorkspace.shared.open(pageURL) } }
    @objc private func showDataFolder() { NSWorkspace.shared.open(dataFolder) }
    @objc private func reloadPage() { if let pageURL { webView.load(URLRequest(url: pageURL)) } }

    // MARK: Web page: links, downloads and dialogs

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.shouldPerformDownload ? .download : .allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(response.canShowMIMEType ? .allow : .download)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { reloadPage() }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedFilename
        panel.beginSheetModal(for: window) { result in
            guard result == .OK, let url = panel.url else { return completionHandler(nil) }
            try? FileManager.default.removeItem(at: url) // the panel already confirmed replacing it
            completionHandler(url)
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        if (error as NSError).code == NSURLErrorCancelled { return }
        NSAlert(error: error).beginSheetModal(for: window)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url, ["http", "https"].contains(url.scheme) { NSWorkspace.shared.open(url) }
        return nil
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.beginSheetModal(for: window) { completionHandler($0 == .OK ? panel.urls : nil) }
    }

    private func dialog(_ message: String, cancel: Bool) -> NSAlert {
        let alert = NSAlert()
        let parts = message.components(separatedBy: "\n\n")
        alert.messageText = parts[0]
        alert.informativeText = parts.dropFirst().joined(separator: "\n\n")
        alert.addButton(withTitle: "OK")
        if cancel { alert.addButton(withTitle: "Cancel") }
        return alert
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        dialog(message, cancel: false).beginSheetModal(for: window) { _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        dialog(message, cancel: true).beginSheetModal(for: window) { completionHandler($0 == .alertFirstButtonReturn) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let alert = dialog(prompt, cancel: true)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = defaultText ?? ""
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { completionHandler($0 == .alertFirstButtonReturn ? field.stringValue : nil) }
    }
}

signal(SIGPIPE, SIG_IGN)
let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApp.setActivationPolicy(.regular)
NSApp.run()
