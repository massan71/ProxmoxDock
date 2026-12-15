import AppKit
import SwiftUI

/// Something the app can do to fix, or look into, a problem.
enum ProblemFix: Hashable, Identifiable {
    case showLog(node: String, upid: String)
    case backUp(guestID: String)          // the guest's details, with Back Up Now
    case start(guestID: String)
    case openGuest(guestID: String)
    case showUpdates
    case upgrade(node: String)
    case reboot(node: String)
    case shell(node: String, command: String)
    case showStorage
    case settings

    var id: String { "\(self)" }

    var title: String {
        switch self {
        case .showLog: return "Show Task Log…"
        case .backUp: return "Back Up Now…"
        case .start: return "Start Again"
        case .openGuest: return "Open Guest…"
        case .showUpdates: return "Show Updates"
        case .upgrade(let n): return "Upgrade \(n)…"
        case .reboot(let n): return "Reboot \(n)…"
        case .shell(let n, let c): return "Run “\(c.count > 40 ? String(c.prefix(40)) + "…" : c)” in \(n) Shell"
        case .showStorage: return "Show Storage"
        case .settings: return "Open Settings"
        }
    }

    var icon: String {
        switch self {
        case .showLog: return "doc.text.magnifyingglass"
        case .backUp: return "externaldrive.badge.plus"
        case .start: return "play.fill"
        case .openGuest: return "info.circle"
        case .showUpdates: return "arrow.down.circle"
        case .upgrade: return "arrow.down.app"
        case .reboot: return "restart"
        case .shell: return "terminal"
        case .showStorage: return "externaldrive"
        case .settings: return "gearshape"
        }
    }

    /// The fixes offered for a problem, the most useful first.
    @MainActor
    static func fixes(for p: Problem, store: Store) -> [ProblemFix] {
        let anyNode = p.node ?? store.onlineNodes.first?.name
        func shell(_ cmd: String, on node: String? = nil) -> ProblemFix? {
            (node ?? anyNode).map { ProblemFix.shell(node: $0, command: cmd) }
        }
        switch p.kind {
        case .failedTask:
            guard let node = p.node, let upid = p.upid else { return [] }
            var out: [ProblemFix] = [.showLog(node: node, upid: upid)]
            let type = store.tasks.first { $0.upid == upid }?.type ?? ""
            if let gid = p.guestID {
                if type == "vzdump" { out.append(.backUp(guestID: gid)) }
                if ["qmstart", "vzstart"].contains(type), store.guests.first(where: { $0.id == gid })?.status != "running" {
                    out.append(.start(guestID: gid))
                }
                out.append(.openGuest(guestID: gid))
            }
            return out
        case .backup:
            guard let gid = p.guestID else { return [] }
            return [.backUp(guestID: gid)]
        case .updates:
            return [.showUpdates] + (p.node.map { [.upgrade(node: $0)] } ?? [])
        case .reboot:
            guard let node = p.node else { return [] }
            return [.reboot(node: node), .showUpdates]
        case .storageFull:
            return [.showStorage, shell("pvesm status && df -h", on: p.node)].compactMap { $0 }
        case .storageUnavailable:
            let name = p.storage ?? ""
            return [shell("pvesm status --storage \(name)", on: p.node), .showStorage].compactMap { $0 }
        case .zfs:
            return [shell("zpool status -v \(p.device ?? "")", on: p.node)].compactMap { $0 }
        case .disk:
            return [shell("smartctl -a \(p.device ?? "")", on: p.node)].compactMap { $0 }
        case .ha:
            var out = [shell("ha-manager status")].compactMap { $0 }
            if let gid = p.guestID { out.append(.openGuest(guestID: gid)) }
            return out
        case .ceph:
            return [shell("ceph health detail")].compactMap { $0 }
        case .quorum:
            return [shell("pvecm status")].compactMap { $0 }
        case .nodeOffline:
            // The node itself can't be reached: look from another one
            let other = store.onlineNodes.first { $0.name != p.node }?.name
            return [other.map { ProblemFix.shell(node: $0, command: "pvecm status") }].compactMap { $0 }
        case .token:
            return [.settings]
        }
    }

    /// One sentence on how to fix the problem.
    static func advice(for p: Problem) -> String {
        switch p.kind {
        case .failedTask: return "Read the task log to see why it failed, fix the cause, then run it again."
        case .backup: return "Back the guest up now, and add it to a backup job (Datacenter → Backup) so it's covered from now on."
        case .updates: return "Review the packages, then upgrade from the node shell."
        case .reboot: return "Reboot the node to run the new kernel. Proxmox shuts its guests down first (HA guests are migrated)."
        case .storageFull: return "Free space: delete old backups, ISO images or unused disks, or tighten the backup retention."
        case .storageUnavailable: return "Check that the storage is mounted or reachable from the node (NFS/SMB server, disk, network)."
        case .zfs: return "Look at zpool status: replace a faulted disk with zpool replace, then let it resilver."
        case .disk: return "The disk reports a SMART failure: back up, then replace it."
        case .ha: return "Check ha-manager status; after fixing the cause, set the resource back to started in Datacenter → HA."
        case .ceph: return "ceph health detail tells which OSDs, PGs or monitors need attention."
        case .quorum: return "Bring the missing nodes back online; pvecm status shows which votes are missing."
        case .nodeOffline: return "Check the node's power and network; pvecm status on another node shows the cluster's view."
        case .token: return "Create a new API token in Datacenter → Permissions → API Tokens and enter it in Settings."
        }
    }
}

/// The "Fix" menu of a problem and everything its actions open (task log, guest details, reboot confirmation).
struct ProblemFixMenu: View {
    let problem: Problem
    @EnvironmentObject var store: Store
    @Environment(\.openWindow) private var openWindow
    @State private var logTask: TaskLogRequest?
    @State private var guest: GuestRef?
    @State private var rebootNode: String?
    @State private var copied: String?

    var body: some View {
        let fixes = ProblemFix.fixes(for: problem, store: store)
        HStack(spacing: 6) {
            if let copied {
                Text("Copied “\(copied)”: paste it in the shell with ⌘V")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    .transition(.opacity)
            }
            if !fixes.isEmpty {
                Menu {
                    ForEach(fixes) { fix in
                        Button { perform(fix) } label: { Label(fix.title, systemImage: fix.icon) }
                    }
                } label: {
                    Label("Fix", systemImage: "wrench.and.screwdriver")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help(ProblemFix.advice(for: problem))
            }
        }
        .sheet(item: $logTask) { TaskLogSheet(request: $0) }
        .sheet(item: $guest) { GuestDetailView(guestID: $0.id) }
        .confirmationDialog(rebootNode.map { "Reboot \($0)?" } ?? "", isPresented: Binding(
            get: { rebootNode != nil }, set: { if !$0 { rebootNode = nil } }
        )) {
            Button("Reboot", role: .destructive) {
                if let node = rebootNode { Task { await store.rebootNode(node) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(rebootMessage)
        }
    }

    private var rebootMessage: String {
        guard let node = rebootNode else { return "" }
        let running = store.guests.filter { $0.node == node && $0.status == "running" }
        let names = running.prefix(6).map(\.displayName).joined(separator: ", ") + (running.count > 6 ? "…" : "")
        return running.isEmpty
            ? "No guests are running on \(node). The node is unreachable until it has restarted."
            : "\(running.count) running guest\(running.count == 1 ? "" : "s") (\(names)) will be shut down by Proxmox first, or migrated if managed by HA. The node is unreachable until it has restarted. Needs Sys.PowerMgmt."
    }

    private func perform(_ fix: ProblemFix) {
        switch fix {
        case .showLog(let node, let upid): logTask = TaskLogRequest(node: node, upid: upid, title: problem.title)
        case .backUp(let gid), .openGuest(let gid): guest = GuestRef(id: gid)
        case .start(let gid):
            if let g = store.guests.first(where: { $0.id == gid }) { Task { await store.power(g, .start) } }
        case .showUpdates: store.requestedSection = .updates
        case .upgrade(let node): openWindow(id: "console", value: ResourceTarget.upgrade(node))
        case .reboot(let node): rebootNode = node
        case .shell(let node, let command):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(command, forType: .string)
            withAnimation { copied = command }
            openWindow(id: "console", value: ResourceTarget.node(node))
            Task {
                try? await Task.sleep(for: .seconds(8))
                withAnimation { if copied == command { copied = nil } }
            }
        case .showStorage: store.requestedSection = .storage
        case .settings:
            NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        }
    }
}

struct GuestRef: Identifiable { var id: String }

struct TaskLogRequest: Identifiable {
    var node: String
    var upid: String
    var title: String
    var id: String { upid }
}

/// The log of a Proxmox task, newest lines last.
struct TaskLogSheet: View {
    let request: TaskLogRequest
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var lines: [String]?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(request.title).font(.headline)
            Text("\(request.node) · \(request.upid)").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            Group {
                if let lines {
                    ScrollViewReader { proxy in
                        ScrollView([.vertical, .horizontal]) {
                            VStack(alignment: .leading, spacing: 1) {
                                ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                                    Text(line.isEmpty ? " " : line)
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundStyle(Self.isError(line) ? Color.red : Color.primary)
                                        .id(i)
                                }
                            }
                            .textSelection(.enabled)
                            .padding(8)
                        }
                        .onAppear { proxy.scrollTo(lines.count - 1, anchor: .bottom) }
                    }
                } else if let error {
                    Text(error).foregroundStyle(.secondary)
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minHeight: 300, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 6).fill(.background.secondary))
            HStack {
                Button("Copy Log") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString((lines ?? []).joined(separator: "\n"), forType: .string)
                }
                .disabled(lines == nil)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 720, height: 480)
        .task {
            do { lines = try await store.api.taskLog(node: request.node, upid: request.upid) }
            catch { self.error = "Couldn't read the log: \(store.describe(error))" }
        }
    }

    static func isError(_ line: String) -> Bool {
        let l = line.lowercased()
        return l.hasPrefix("error") || l.contains("task error") || l.contains("failed") || l.hasPrefix("err:")
    }
}
