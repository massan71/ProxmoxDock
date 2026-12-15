import SwiftUI

/// Updates: the packages waiting to be installed on each node, whether a node needs a reboot
/// for a new kernel, and shortcuts to refresh the package list and to upgrade.
struct UpdatesView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if store.isCheckingUpdates {
                    ProgressView().controlSize(.small)
                    Text("Checking…").foregroundStyle(.secondary)
                } else if let at = store.updatesCheckedAt {
                    Text("Checked \(Fmt.relative(at))").foregroundStyle(.secondary)
                        .help("ProxmoxDock reads the list every hour. Proxmox refreshes it itself once a day; use Refresh Package List to fetch it now.")
                }
                Spacer()
                Button("Check Now") { Task { await store.loadUpdates() } }
                    .disabled(store.isCheckingUpdates || !store.checkUpdates)
            }
            .font(.callout)
            .padding(10)
            Divider()

            if !store.checkUpdates {
                ContentUnavailableView {
                    Label("Update Checks Are Off", systemImage: "arrow.down.circle")
                } description: {
                    Text("Turn on “Check for available updates” in Settings → Health Checks.")
                } actions: {
                    Button("Turn On") { store.checkUpdates = true; Task { await store.loadUpdates() } }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let reason = store.updatesUnavailable {
                            Label(reason, systemImage: "lock.fill").font(.callout).foregroundStyle(.orange)
                        }
                        ForEach(store.onlineNodes, id: \.name) { node in
                            NodeUpdatesCard(node: node.name)
                        }
                        let offline = store.nodes.filter { !$0.online }.map(\.name)
                        if !offline.isEmpty {
                            Text("Offline, not checked: \(offline.joined(separator: ", "))").font(.caption).foregroundStyle(.secondary)
                        }
                        Text("Upgrade opens the node shell running the Proxmox upgrade (apt dist-upgrade), as the Upgrade button in the Proxmox web interface does: you review and confirm the changes there. Proxmox allows it only when you log in as root@pam.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(16)
                }
            }
        }
    }
}

private struct NodeUpdatesCard: View {
    let node: String
    @EnvironmentObject var store: Store
    @Environment(\.openWindow) private var openWindow
    @State private var expanded = true

    private var packages: [AptPackage]? { store.updates[node] }
    private var kernel: KernelStatus? { store.kernels[node] }
    private var refreshing: Bool { store.tracked.contains { $0.node == node && !$0.finished && $0.title.hasPrefix("Refresh package list") } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let k = kernel, k.needsReboot {
                Label {
                    Text("Reboot needed: kernel \(k.newestInstalled ?? "") is installed, \(k.running) is running. Move or shut down the guests first if needed.")
                } icon: {
                    Image(systemName: "restart.circle.fill").foregroundStyle(.orange)
                }
                .font(.callout)
            }
            if store.canRefreshPackageIndex[node] == false {
                Text("The list is the one Proxmox refreshes once a day: the API token can't refresh it (needs Sys.Modify on /nodes/\(node)).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let packages, !packages.isEmpty {
                if packages.contains(where: \.isKernel) {
                    Label("Includes a new kernel: the node needs a reboot after upgrading.", systemImage: "cpu")
                        .font(.caption).foregroundStyle(.secondary)
                }
                DisclosureGroup(isExpanded: $expanded) {
                    VStack(spacing: 0) {
                        ForEach(packages) { p in
                            PackageRow(package: p)
                            if p.id != packages.last?.id { Divider() }
                        }
                    }
                    .padding(.top, 6)
                } label: {
                    Text(expanded ? "Packages" : "Show \(packages.count) package\(packages.count == 1 ? "" : "s")")
                        .font(.callout.weight(.medium))
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(.background.secondary))
        .onAppear { expanded = (packages?.count ?? 0) <= 40 }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "server.rack").foregroundStyle(.secondary)
            Text(node).font(.headline)
            status
            Spacer()
            Button {
                Task { await store.refreshPackageIndex(node: node) }
            } label: {
                if refreshing { ProgressView().controlSize(.small) } else { Text("Refresh Package List") }
            }
            .disabled(refreshing || store.canRefreshPackageIndex[node] == false)
            .help(store.canRefreshPackageIndex[node] == false
                  ? "The API token lacks Sys.Modify on /nodes/\(node), so it can't run apt update. Proxmox refreshes the list itself once a day."
                  : "Runs apt update on \(node) to fetch the latest package lists (needs Sys.Modify)")
            Button("Upgrade…") { openWindow(id: "console", value: ResourceTarget.upgrade(node)) }
                .disabled((packages ?? []).isEmpty)
                .help("Opens the \(node) shell running the upgrade; you confirm it there (root@pam only)")
        }
    }

    @ViewBuilder
    private var status: some View {
        if let packages {
            if packages.isEmpty {
                Label("Up to date", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.callout)
            } else {
                let proxmox = packages.filter(\.isProxmox).count
                Label("\(packages.count) update\(packages.count == 1 ? "" : "s")\(proxmox > 0 ? " · \(proxmox) from Proxmox" : "")",
                      systemImage: "arrow.down.circle.fill")
                    .foregroundStyle(.blue).font(.callout)
            }
        } else if store.isCheckingUpdates {
            ProgressView().controlSize(.small)
        } else {
            Text("Not checked").foregroundStyle(.secondary).font(.callout)
        }
        if let k = kernel {
            Text("kernel \(k.running)").font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct PackageRow: View {
    let package: AptPackage

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: package.isKernel ? "cpu" : (package.isProxmox ? "shippingbox.fill" : "shippingbox"))
                .foregroundStyle(package.isKernel ? .orange : .secondary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(package.package).font(.callout.weight(.medium)).textSelection(.enabled)
                if !package.summary.isEmpty {
                    Text(package.summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            Text("\(package.oldVersion ?? "new") → \(package.version)")
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
            if let origin = package.origin {
                Text(origin).font(.caption2).foregroundStyle(.secondary).frame(width: 60, alignment: .trailing)
            }
        }
        .padding(.vertical, 4)
        .help(package.description ?? package.package)
    }
}
