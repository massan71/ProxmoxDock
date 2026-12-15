import AppKit
import SwiftUI
import WebKit

/// A node, VM or container shown in its own window (console or performance).
struct ResourceTarget: Codable, Hashable, Identifiable {
    /// `upgrade` is the node shell running the Proxmox upgrade command (apt dist-upgrade), as the
    /// Upgrade button in the Proxmox Updates panel opens it.
    enum Kind: String, Codable { case node, qemu, lxc, upgrade }
    var kind: Kind
    var node: String
    var vmid: Int?
    var name: String
    /// A command typed into the node shell once it is ready (one-click installs)
    var command: String? = nil

    var id: String { "\(kind.rawValue)/\(node)/\(vmid ?? 0)" + (command.map { "/\($0.hashValue)" } ?? "") }

    var title: String {
        switch kind {
        case .node: return "Shell – \(node)"
        case .upgrade: return "Upgrade – \(node)"
        case .qemu: return "\(name) (VM \(vmid ?? 0))"
        case .lxc: return "\(name) (CT \(vmid ?? 0))"
        }
    }

    static func node(_ name: String) -> ResourceTarget { ResourceTarget(kind: .node, node: name, vmid: nil, name: name) }
    static func upgrade(_ name: String) -> ResourceTarget { ResourceTarget(kind: .upgrade, node: name, vmid: nil, name: name) }
    /// The node shell, running `command` as soon as the shell prompt appears.
    static func node(_ name: String, running command: String) -> ResourceTarget {
        ResourceTarget(kind: .node, node: name, vmid: nil, name: name, command: command)
    }
    static func guest(_ g: Guest) -> ResourceTarget {
        ResourceTarget(kind: g.kind == .qemu ? .qemu : .lxc, node: g.node, vmid: g.vmid, name: g.displayName)
    }

    /// The Proxmox web interface, where the user logs in to get a ticket.
    static func loginURL(base: String) -> URL? { URL(string: ProxmoxAPI.normalizedBase(base) + "/") }

    /// The Proxmox web interface's own console page, the one it opens in a new window.
    /// API tokens can't open consoles, so this page asks for a Proxmox login the first time.
    func url(base: String) -> URL? {
        var comps = URLComponents(string: ProxmoxAPI.normalizedBase(base) + "/")
        var q = [URLQueryItem(name: "node", value: node)]
        switch kind {
        case .node:
            q += [URLQueryItem(name: "console", value: "shell"), URLQueryItem(name: "xtermjs", value: "1")]
        case .upgrade:
            q += [URLQueryItem(name: "console", value: "upgrade"), URLQueryItem(name: "xtermjs", value: "1")]
        case .qemu:
            q += [URLQueryItem(name: "console", value: "kvm"), URLQueryItem(name: "novnc", value: "1"),
                  URLQueryItem(name: "vmid", value: vmid.map(String.init)), URLQueryItem(name: "vmname", value: name),
                  URLQueryItem(name: "resize", value: "scale")]
        case .lxc:
            q += [URLQueryItem(name: "console", value: "lxc"), URLQueryItem(name: "xtermjs", value: "1"),
                  URLQueryItem(name: "vmid", value: vmid.map(String.init)), URLQueryItem(name: "vmname", value: name)]
        }
        comps?.queryItems = q
        return comps?.url
    }
}

/// A window with the console of a node, VM or container.
struct ConsoleWindow: View {
    let target: ResourceTarget
    @EnvironmentObject var store: Store
    @StateObject private var model = ConsoleModel()

    var body: some View {
        VStack(spacing: 0) {
            if let problem = model.problem {
                HStack(alignment: .top) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(problem).font(.callout).textSelection(.enabled)
                    Spacer()
                }
                .padding(10)
                .background(.orange.opacity(0.12))
            }
            if model.needsLogin {
                HStack(alignment: .top) {
                    Image(systemName: "person.badge.key.fill").foregroundStyle(.blue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Log in with your Proxmox user to open the console (API tokens can't open consoles).")
                            .font(.callout)
                        Text("The console opens as soon as you're logged in, and the login is kept for about 2 hours. ProxmoxDock doesn't see or store your password.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(10)
                .background(.blue.opacity(0.10))
            }
            if let command = target.command {
                CommandBanner(command: command, state: model.commandState)
            }
            if let url = target.url(base: store.baseURL), let login = ResourceTarget.loginURL(base: store.baseURL) {
                ConsoleWebView(consoleURL: url, loginURL: login, command: target.command, model: model)
            } else {
                ContentUnavailableView("Server not configured", systemImage: "server.rack",
                                       description: Text("Set the server URL in Settings."))
            }
        }
        .navigationTitle(target.title)
        .navigationSubtitle(model.isLoading ? "Loading…" : "")
        .toolbar {
            ToolbarItemGroup {
                Button { model.reload() } label: { Label("Reconnect", systemImage: "arrow.clockwise") }
                    .help("Reload the console")
                Button {
                    if let url = target.url(base: store.baseURL) { NSWorkspace.shared.open(url) }
                } label: { Label("Open in Browser", systemImage: "safari") }
                    .help("Open this console in your web browser")
            }
        }
        .frame(minWidth: 720, minHeight: 480)
    }
}

/// Opens the console once there is a valid Proxmox login ticket; otherwise shows the Proxmox
/// login page and switches to the console as soon as the ticket cookie appears.
@MainActor
final class ConsoleModel: NSObject, ObservableObject, WKHTTPCookieStoreObserver {
    enum CommandState: Equatable { case waiting, sent, timeout }
    @Published var commandState: CommandState = .waiting
    /// Typed into the shell once, when its prompt appears
    var pendingCommand: String?
    @Published var isLoading = false
    @Published var problem: String?
    @Published var needsLogin = false
    weak var webView: WKWebView?
    var consoleURL: URL?
    var loginURL: URL?
    private var observing = false

    func start() {
        problem = nil
        Task { await route() }
    }

    func reload() { start() }

    /// After the console page has loaded: waits for the shell to connect and show its prompt, then
    /// sends the command as if typed (through the page's own terminal connection), followed by Return.
    func runPendingCommand() {
        guard let command = pendingCommand, commandState == .waiting, let webView,
              webView.url?.query?.contains("console=shell") == true else { return }
        guard let data = try? JSONEncoder().encode(command), let json = String(data: data, encoding: .utf8) else { return }
        let js = """
        (function(cmd) {
          if (window.__pdockStarted) return; window.__pdockStarted = true;
          var t0 = Date.now();
          function post(m) { try { window.webkit.messageHandlers.proxmoxdock.postMessage(m); } catch (e) {} }
          function cursorLine() {
            var b = term.buffer.active, l = b.getLine(b.baseY + b.cursorY);
            return l ? l.translateToString(true) : '';
          }
          function tick() {
            try {
              if (typeof term !== 'undefined' && term && typeof states !== 'undefined' && state === states.connected
                  && /[#$]\\s*$/.test(cursorLine())) {
                var data = cmd + '\\r';
                socket.send('0:' + unescape(encodeURIComponent(data)).length.toString() + ':' + data);
                post('sent');
                return;
              }
            } catch (e) {}
            if (Date.now() - t0 > 60000) { post('timeout'); return; }
            setTimeout(tick, 500);
          }
          tick();
        })(\(json));
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    func commandMessage(_ body: String) {
        switch body {
        case "sent": commandState = .sent; pendingCommand = nil
        case "timeout": commandState = .timeout
        default: break
        }
    }

    private func route() async {
        guard let webView, let consoleURL, let loginURL else { return }
        let cookies = webView.configuration.websiteDataStore.httpCookieStore
        if await Self.hasValidTicket(cookies, host: consoleURL.host) {
            needsLogin = false
            stopObserving(cookies)
            webView.load(URLRequest(url: consoleURL))
        } else {
            needsLogin = true
            if !observing {
                cookies.add(self)
                observing = true
            }
            webView.load(URLRequest(url: loginURL))
        }
    }

    private func stopObserving(_ cookies: WKHTTPCookieStore) {
        guard observing else { return }
        cookies.remove(self)
        observing = false
    }

    nonisolated func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        Task { @MainActor in
            guard needsLogin, let consoleURL, await Self.hasValidTicket(cookieStore, host: consoleURL.host) else { return }
            needsLogin = false
            stopObserving(cookieStore)
            webView?.load(URLRequest(url: consoleURL))
        }
    }

    /// Whether the store holds a Proxmox ticket for this host that hasn't expired.
    static func hasValidTicket(_ store: WKHTTPCookieStore, host: String?) async -> Bool {
        guard let host = host?.lowercased() else { return false }
        let cookies = await store.allCookies()
        guard let cookie = cookies.first(where: {
            $0.name == "PVEAuthCookie" && $0.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) == host
        }) else { return false }
        if let expires = cookie.expiresDate, expires < Date() { return false }
        return ticketIsFresh(cookie.value)
    }

    /// Proxmox tickets look like "PVE:user@realm:<hex creation time>::<signature>" and are valid
    /// for 2 hours. Unknown formats are left for the server to judge.
    nonisolated static func ticketIsFresh(_ raw: String, now: Date = Date()) -> Bool {
        let value = raw.removingPercentEncoding ?? raw
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count >= 3, parts[0] == "PVE", let created = UInt64(parts[2], radix: 16) else { return true }
        return now.timeIntervalSince1970 - Double(created) < 2 * 3600 - 120
    }
}

/// WKWebView that accepts the server's certificate only if macOS trusts it or it is the one
/// the user trusted in Settings (same rule as the API client). Cookies persist, so the
/// Proxmox login is remembered until its ticket expires.
struct ConsoleWebView: NSViewRepresentable {
    let consoleURL: URL
    let loginURL: URL
    var command: String? = nil
    let model: ConsoleModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.userContentController.add(WeakMessageHandler(context.coordinator), name: "proxmoxdock")
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.allowsMagnification = true
        model.webView = view
        model.consoleURL = consoleURL
        model.loginURL = loginURL
        model.pendingCommand = command
        model.start()
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        let model: ConsoleModel
        init(model: ConsoleModel) { self.model = model }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? String else { return }
            Task { @MainActor in model.commandMessage(body) }
        }

        func webView(_ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge) async
            -> (URLSession.AuthChallengeDisposition, URLCredential?) {
            guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
                  let trust = challenge.protectionSpace.serverTrust else {
                return (.performDefaultHandling, nil)
            }
            if SecTrustEvaluateWithError(trust, nil) { return (.useCredential, URLCredential(trust: trust)) }
            let fingerprint = CertificateTrust.leafFingerprint(trust)
            if let fingerprint, fingerprint == CertificateTrust.shared.pinned {
                return (.useCredential, URLCredential(trust: trust))
            }
            await MainActor.run {
                model.problem = "The server's certificate isn't the one you trusted in Settings\(fingerprint.map { " (it presented \($0))" } ?? ""). Review it in Settings, then reconnect."
            }
            return (.cancelAuthenticationChallenge, nil)
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            Task { @MainActor in model.isLoading = true }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                model.isLoading = false
                model.runPendingCommand()
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            fail(error)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            fail(error)
        }

        private func fail(_ error: Error) {
            let ns = error as NSError
            Task { @MainActor in
                model.isLoading = false
                // A refused certificate already set a clearer message
                if model.problem == nil, ns.code != NSURLErrorCancelled {
                    model.problem = "Could not load the console: \(error.localizedDescription)"
                }
            }
        }

        // Links that open a new window (e.g. help) go to the default browser
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = navigationAction.request.url { NSWorkspace.shared.open(url) }
            return nil
        }

        // Proxmox uses JavaScript confirm/alert dialogs in places
        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo) async {
            let alert = NSAlert()
            alert.messageText = message
            alert.runModal()
        }

        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo) async -> Bool {
            let alert = NSAlert()
            alert.messageText = message
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Cancel")
            return alert.runModal() == .alertFirstButtonReturn
        }
    }
}


/// Avoids the retain cycle between WKUserContentController and the coordinator.
final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(c, didReceive: message)
    }
}

/// Above a console that runs a command: what will run and whether it has started.
private struct CommandBanner: View {
    let command: String
    let state: ConsoleModel.CommandState

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            switch state {
            case .waiting:
                ProgressView().controlSize(.small)
                Text("Waiting for the shell to run:").font(.callout)
            case .sent:
                Image(systemName: "play.circle.fill").foregroundStyle(.green)
                Text("Started:").font(.callout)
            case .timeout:
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text("The shell prompt didn't appear, so nothing was run. The command is in the clipboard: paste it with ⌘V and press Return.")
                    .font(.callout)
            }
            Text(command).font(.system(.caption, design: .monospaced)).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            Spacer()
        }
        .padding(10)
        .background(state == .timeout ? Color.orange.opacity(0.12) : Color.green.opacity(0.10))
    }
}
