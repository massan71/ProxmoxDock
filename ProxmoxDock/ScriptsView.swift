import AppKit
import SwiftUI

/// The community-scripts.org catalog, kept for the session and cached on disk for a day.
@MainActor
final class ScriptCatalogModel: ObservableObject {
    static let shared = ScriptCatalogModel()

    @Published private(set) var catalog: CommunityCatalog?
    @Published private(set) var isLoading = false
    @Published var error: String?

    private init() { catalog = CommunityCatalog.cached() }

    func load(force: Bool = false) async {
        guard !isLoading, force || catalog == nil || catalog!.isStale else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let fresh = try await CommunityCatalog.download()
            catalog = fresh
            fresh.save()
            error = nil
        } catch {
            self.error = "Could not load the catalog: \(error.localizedDescription)"
        }
    }
}

/// Browse the Proxmox VE Helper-Scripts and install one from a node shell.
struct ScriptsView: View {
    @EnvironmentObject var store: Store
    @ObservedObject private var model = ScriptCatalogModel.shared
    @State private var search = ""
    @State private var category = ""
    @State private var kind: CommunityScript.Kind?
    @State private var selected: CommunityScript?

    private var filtered: [CommunityScript] {
        (model.catalog?.scripts ?? []).filter { s in
            (kind == nil || s.kind == kind) &&
            (category.isEmpty || s.categories.contains(category)) &&
            (search.isEmpty || s.name.localizedCaseInsensitiveContains(search) || s.summary.localizedCaseInsensitiveContains(search)
                || s.slug.localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let err = model.error { ErrorBanner(message: err) { model.error = nil } }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 12)], spacing: 12) {
                    ForEach(filtered) { s in
                        Button { selected = s } label: { ScriptCard(script: s) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .overlay {
                if model.catalog == nil && model.isLoading {
                    ProgressView("Loading community-scripts.org…")
                } else if model.catalog != nil && filtered.isEmpty {
                    ContentUnavailableView.search
                }
            }
            HStack {
                Text("\(filtered.count) of \(model.catalog?.scripts.count ?? 0) scripts from community-scripts.org")
                if let fetched = model.catalog?.fetched { Text("· updated \(Fmt.relative(fetched))") }
                Spacer()
                Link("community-scripts.org", destination: URL(string: "https://community-scripts.org")!)
            }
            .font(.caption).foregroundStyle(.secondary)
            .padding(.horizontal, 16).padding(.vertical, 8)
        }
        .searchable(text: $search, prompt: "Search apps and tools")
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Picker("Type", selection: $kind) {
                    Text("All types").tag(CommunityScript.Kind?.none)
                    ForEach(CommunityScript.Kind.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
                }
                .frame(width: 140)
                Picker("Category", selection: $category) {
                    Text("All categories").tag("")
                    ForEach(model.catalog?.categories ?? [], id: \.self) { Text($0).tag($0) }
                }
                .frame(width: 200)
            }
            ToolbarItem {
                Button { Task { await model.load(force: true) } } label: { Label("Reload Catalog", systemImage: "arrow.triangle.2.circlepath") }
                    .help("Reload the catalog from community-scripts.org")
                    .disabled(model.isLoading)
            }
        }
        .task { await model.load() }
        .sheet(item: $selected) { ScriptDetailView(script: $0) }
    }
}

struct ScriptLogo: View {
    let url: URL?
    var size: CGFloat = 36

    var body: some View {
        AsyncImage(url: url) { image in
            image.resizable().scaledToFit()
        } placeholder: {
            Image(systemName: "app.dashed").resizable().scaledToFit().foregroundStyle(.tertiary).padding(size / 6)
        }
        .frame(width: size, height: size)
    }
}

struct ScriptCard: View {
    let script: CommunityScript

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ScriptLogo(url: script.logo)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(script.name).font(.headline).lineLimit(1)
                    Spacer(minLength: 4)
                    Label(script.kind.label, systemImage: script.kind.icon).labelStyle(.iconOnly)
                        .foregroundStyle(.secondary).help(script.kind.label)
                }
                Text(script.summary).font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 86, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10).fill(.background.secondary))
        .contentShape(Rectangle())
    }
}

/// Script details; Install copies the official command and opens the chosen node's shell.
struct ScriptDetailView: View {
    let script: CommunityScript
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @State private var variant = 0
    @State private var node = ""
    @State private var fileExists: Bool?
    @State private var copied = false

    private var current: CommunityScript.Variant { script.variants[min(variant, script.variants.count - 1)] }
    private var command: String { CommunityScript.command(for: current.path) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                ScriptLogo(url: script.logo, size: 52)
                VStack(alignment: .leading, spacing: 4) {
                    Text(script.name).font(.title2.bold())
                    HStack(spacing: 8) {
                        Label(script.kind.label, systemImage: script.kind.icon)
                        if !script.categories.isEmpty { Text(script.categories.joined(separator: ", ")) }
                        if let u = script.updated { Text("· updated \(u)") }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(script.summary).textSelection(.enabled)
                    details
                    ForEach(script.notes, id: \.self) { note in
                        Label(note.text, systemImage: note.type == "warning" || note.type == "danger" ? "exclamationmark.triangle.fill" : "info.circle")
                            .font(.callout)
                            .foregroundStyle(note.type == "danger" ? Color.red : (note.type == "warning" ? Color.orange : Color.secondary))
                            .textSelection(.enabled)
                    }
                }
            }
            .frame(maxHeight: 220)

            Divider()
            installSection
        }
        .padding(20)
        .frame(width: 600)
        .task(id: current.path) {
            fileExists = nil
            fileExists = await CommunityCatalog.exists(current.path)
        }
        .onAppear { node = store.onlineNodes.first?.name ?? "" }
    }

    @ViewBuilder
    private var details: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
            if current.cpu != nil || current.ram != nil || current.disk != nil {
                GridRow {
                    Text("Resources").foregroundStyle(.secondary)
                    Text([current.cpu.map { "\($0) CPU" }, current.ram.map { "\($0) MB RAM" }, current.disk.map { "\($0) GB disk" },
                          [current.os, current.osVersion].compactMap { $0 }.joined(separator: " ").nilIfEmpty]
                        .compactMap { $0 }.joined(separator: " · "))
                }
            }
            if let port = script.port {
                GridRow { Text("Web port").foregroundStyle(.secondary); Text(String(port)) }
            }
            if script.defaultUser != nil || script.defaultPassword != nil {
                GridRow {
                    Text("Default login").foregroundStyle(.secondary)
                    Text([script.defaultUser, script.defaultPassword].compactMap { $0 }.joined(separator: " / ")).textSelection(.enabled)
                }
            }
            GridRow {
                Text("Links").foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    if let u = script.pageURL { Link("Script page", destination: u) }
                    if let u = CommunityScript.sourceURL(for: current.path) { Link("Source code", destination: u) }
                    if let u = script.website { Link("Website", destination: u) }
                    if let u = script.documentation { Link("Docs", destination: u) }
                }
            }
        }
        .font(.callout)
    }

    @ViewBuilder
    private var installSection: some View {
        if script.variants.count > 1 {
            Picker("Variant", selection: $variant) {
                ForEach(script.variants.indices, id: \.self) { Text(script.variants[$0].name).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 260)
        }
        Text(command)
            .font(.system(.caption, design: .monospaced))
            .textSelection(.enabled)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.5)))
        if fileExists == false {
            Label("This script file isn't in the repository right now; the command would fail.", systemImage: "xmark.octagon.fill")
                .font(.caption).foregroundStyle(.red)
        }
        Label("This command runs as root on the Proxmox host and downloads the script from GitHub. Read the source code first, as with any installer. The script then asks Default or Advanced and creates the \(script.kind == .vm ? "VM" : (script.kind == .container ? "container" : "changes")).",
              systemImage: "exclamationmark.shield")
            .font(.caption).foregroundStyle(.secondary)
        HStack {
            if store.onlineNodes.count > 1 {
                Picker("Node", selection: $node) {
                    ForEach(store.onlineNodes) { Text($0.name).tag($0.name) }
                }
                .frame(width: 200)
            }
            Spacer()
            Button(copied ? "Copied" : "Copy Command") { copy() }
            Button {
                copy()
                dismiss()
                if !node.isEmpty { openWindow(id: "console", value: ResourceTarget.node(node)) }
            } label: { Label("Copy and Open \(node.isEmpty ? "Node" : node) Shell", systemImage: "terminal") }
            .buttonStyle(.borderedProminent)
            .disabled(node.isEmpty || fileExists == false)
            .help("Copies the command; paste it in the shell with ⌘V and press Return")
            Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
        }
        Text("In the shell, paste with ⌘V and press Return to start the installer.")
            .font(.caption).foregroundStyle(.secondary)
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
        copied = true
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
