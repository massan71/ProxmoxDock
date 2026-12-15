import SwiftUI

/// Creates a VM or an LXC container with the essentials: node, ID, name, CPU, memory, disk,
/// network and the OS (an ISO for a VM, a template for a container).
struct NewGuestView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss

    @State var kind: Guest.Kind
    @State private var node = ""
    @State private var vmid = ""
    @State private var name = ""
    @State private var cores = 2
    @State private var memoryMB = 2048
    @State private var diskGB = 16
    @State private var diskStorage = ""
    @State private var bridge = ""
    @State private var startAfter = true
    @State private var onBoot = false

    // VM
    @State private var isoStorageVolumes: [StorageVolume] = []
    @State private var iso = ""
    @State private var osType = "l26"
    @State private var uefi = false
    @State private var guestAgent = true

    // Container
    @State private var templates: [StorageVolume] = []
    @State private var template = ""
    @State private var password = ""
    @State private var password2 = ""
    @State private var sshKey = ""
    @State private var unprivileged = true
    @State private var nesting = true
    @State private var dhcp = true
    @State private var ipCIDR = ""
    @State private var gateway = ""
    @State private var appliances: [Appliance] = []
    @State private var templateStorages: [NodeStorage] = []
    @State private var downloading: String?

    // Node data
    @State private var diskStorages: [NodeStorage] = []
    @State private var bridges: [String] = []
    @State private var canAllocate: Bool?
    @State private var loading = false
    @State private var loadError: String?

    private var isVM: Bool { kind == .qemu }
    private var vmidNumber: Int? { Int(vmid.trimmingCharacters(in: .whitespaces)) }
    private var idTaken: Bool { vmidNumber.map { id in store.guests.contains { $0.vmid == id } } ?? false }
    private var nameValid: Bool {
        name.isEmpty || name.range(of: #"^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9-]+)*$"#, options: .regularExpression) != nil
    }

    private var problems: [String] {
        var out: [String] = []
        if node.isEmpty { out.append("Choose a node.") }
        if vmidNumber == nil || (vmidNumber ?? 0) < 100 { out.append("The ID must be a number from 100.") } else if idTaken { out.append("ID \(vmid) is already used.") }
        if !nameValid { out.append("The name may contain only letters, digits, - and dots.") }
        if diskStorage.isEmpty { out.append("Choose a storage for the disk.") }
        if bridge.isEmpty { out.append("Choose a network bridge.") }
        if !isVM {
            if template.isEmpty { out.append("Choose a template (or download one).") }
            if password.isEmpty && sshKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append("Set a root password or an SSH key.") }
            if !password.isEmpty && password.count < 5 { out.append("The password needs at least 5 characters.") }
            if password != password2 { out.append("The passwords don't match.") }
            if !dhcp && !ipCIDR.contains("/") { out.append("Enter the IP address with its prefix, e.g. 192.168.1.50/24.") }
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Picker("", selection: $kind) {
                    Label("Virtual Machine", systemImage: "desktopcomputer").tag(Guest.Kind.qemu)
                    Label("Container (LXC)", systemImage: "shippingbox").tag(Guest.Kind.lxc)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 320)
                Spacer()
                if loading { ProgressView().controlSize(.small) }
            }

            if canAllocate == false {
                Label("The API token lacks VM.Allocate, so Proxmox will probably refuse to create it (unless the right is granted on a pool).",
                      systemImage: "lock.fill")
                    .font(.callout).foregroundStyle(.orange)
            }
            if let loadError { Text(loadError).font(.callout).foregroundStyle(.red) }

            Form {
                Section {
                    Picker("Node", selection: $node) {
                        ForEach(store.onlineNodes) { Text($0.name).tag($0.name) }
                    }
                    HStack {
                        TextField("ID", text: $vmid).frame(width: 160)
                        if idTaken { Text("in use").font(.caption).foregroundStyle(.red) }
                    }
                    TextField(isVM ? "Name" : "Hostname", text: $name, prompt: Text(isVM ? "e.g. debian-vm" : "e.g. web01"))
                }
                Section("Resources") {
                    Stepper("CPU cores: \(cores)", value: $cores, in: 1...128)
                    Stepper("Memory: \(memoryLabel)", value: $memoryMB, in: 256...1_048_576, step: memoryMB < 2048 ? 256 : 1024)
                    HStack {
                        Picker("Disk", selection: $diskStorage) {
                            ForEach(diskStorages) { s in
                                Text(s.avail.map { "\(s.storage) (\(Fmt.bytes($0)) free)" } ?? s.storage).tag(s.storage)
                            }
                        }
                        Stepper("\(diskGB) GB", value: $diskGB, in: 1...65536, step: diskGB < 32 ? 1 : 8).fixedSize()
                    }
                    Picker("Network", selection: $bridge) {
                        ForEach(bridges, id: \.self) { Text($0).tag($0) }
                    }
                }
                if isVM { vmSection } else { containerSection }
                Section {
                    Toggle("Start after creation", isOn: $startAfter)
                    Toggle("Start at boot", isOn: $onBoot)
                }
            }
            .formStyle(.grouped)

            if let first = problems.first {
                Text(first).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Text(isVM ? "Needs VM.Allocate, Datastore.AllocateSpace on the storage and SDN.Use on the bridge."
                          : "Needs VM.Allocate, Datastore.AllocateSpace on the storage and SDN.Use on the bridge (Sys.Modify for privileged containers).")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isVM ? "Create VM" : "Create Container") { create() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!problems.isEmpty || loading)
            }
        }
        .padding(20)
        .frame(width: 620, height: 720)
        .onAppear {
            if node.isEmpty { node = store.onlineNodes.first?.name ?? "" }
        }
        .task(id: node) { await loadNode() }
        .task(id: kind) { await loadNode() }
    }

    private var memoryLabel: String {
        memoryMB >= 1024 && memoryMB % 1024 == 0 ? "\(memoryMB / 1024) GB" : "\(memoryMB) MB"
    }

    // MARK: VM

    @ViewBuilder
    private var vmSection: some View {
        Section("Operating System") {
            Picker("ISO image", selection: $iso) {
                Text("None (attach later)").tag("")
                ForEach(isoStorageVolumes) { Text($0.fileName).tag($0.volid) }
            }
            Picker("Type", selection: $osType) {
                Text("Linux (6.x kernel)").tag("l26")
                Text("Windows 11 / Server 2022+").tag("win11")
                Text("Windows 10 / Server 2016–2019").tag("win10")
                Text("Other").tag("other")
            }
            Toggle("UEFI firmware (OVMF)", isOn: $uefi)
                .help("Needed by Windows 11 and some modern systems; adds an EFI disk on the same storage")
            Toggle("QEMU guest agent", isOn: $guestAgent)
                .help("Lets Proxmox read the VM's IP addresses and shut it down cleanly; install qemu-guest-agent inside the VM")
            if osType == "win11" {
                Text("Windows 11 gets UEFI with Secure Boot keys and a TPM 2.0 state disk. Windows needs the VirtIO drivers ISO to see the disk.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Container

    @ViewBuilder
    private var containerSection: some View {
        Section("Template") {
            Picker("Template", selection: $template) {
                if templates.isEmpty { Text("No templates on \(node)").tag("") }
                ForEach(templates) { Text($0.fileName).tag($0.volid) }
            }
            HStack {
                Menu(downloading.map { "Downloading \($0)…" } ?? "Download a Template") {
                    let system = appliances.filter { $0.section == "system" }
                    ForEach(system.isEmpty ? appliances : system) { a in
                        Button(a.headline.isEmpty ? a.template : "\(a.headline) (\(a.template))") { download(a) }
                    }
                }
                .disabled(appliances.isEmpty || templateStorages.isEmpty || downloading != nil)
                if downloading != nil { ProgressView().controlSize(.small) }
            }
        }
        Section("Access") {
            SecureField("Root password", text: $password)
            SecureField("Confirm password", text: $password2)
            TextField("SSH public key (optional)", text: $sshKey, axis: .vertical).lineLimit(1...3)
        }
        Section("Options") {
            Toggle("Unprivileged container", isOn: $unprivileged)
                .help("Recommended: root in the container isn't root on the host")
            Toggle("Nesting", isOn: $nesting)
                .help("Needed by systemd in recent distributions and by Docker inside the container")
            Toggle("DHCP", isOn: $dhcp)
            if !dhcp {
                TextField("IPv4 address", text: $ipCIDR, prompt: Text("192.168.1.50/24"))
                TextField("Gateway", text: $gateway, prompt: Text("192.168.1.1"))
            }
        }
    }

    // MARK: Loading

    private func loadNode() async {
        guard !node.isEmpty else { return }
        loading = true
        defer { loading = false }
        loadError = nil
        let api = store.api
        let n = node
        if vmid.isEmpty || idTaken, let id = try? await api.nextID() { vmid = String(id) }
        if canAllocate == nil, let privs = try? await api.privileges(path: "/vms") { canAllocate = privs.contains("VM.Allocate") }

        async let disks = try? api.storages(node: n, content: isVM ? "images" : "rootdir")
        async let nets = try? api.bridges(node: n)
        diskStorages = (await disks ?? []).filter(\.active).sorted { $0.storage < $1.storage }
        bridges = await nets ?? []
        if !diskStorages.contains(where: { $0.storage == diskStorage }) {
            diskStorage = diskStorages.first { $0.storage == "local-lvm" }?.storage ?? diskStorages.first?.storage ?? ""
        }
        if !bridges.contains(bridge) { bridge = bridges.contains("vmbr0") ? "vmbr0" : (bridges.first ?? "") }
        if diskStorages.isEmpty { loadError = "No storage on \(n) accepts \(isVM ? "VM disks" : "container volumes"), or the token can't see it (Datastore.Audit)." }

        if isVM {
            isoStorageVolumes = await volumes(api: api, node: n, content: "iso")
            if !isoStorageVolumes.contains(where: { $0.volid == iso }) { iso = "" }
        } else {
            await loadTemplates(api: api, node: n)
            if appliances.isEmpty { appliances = (try? await api.appliances(node: n)) ?? [] }
        }
    }

    private func loadTemplates(api: ProxmoxAPI, node n: String) async {
        templateStorages = ((try? await api.storages(node: n, content: "vztmpl")) ?? []).filter(\.active)
        templates = await volumes(api: api, node: n, content: "vztmpl").sorted { $0.fileName > $1.fileName }
        if !templates.contains(where: { $0.volid == template }) {
            template = templates.first { $0.fileName.hasPrefix("debian") }?.volid ?? templates.first?.volid ?? ""
        }
    }

    private func volumes(api: ProxmoxAPI, node n: String, content: String) async -> [StorageVolume] {
        let storages = ((try? await api.storages(node: n, content: content)) ?? []).filter(\.active)
        var all: [StorageVolume] = []
        for s in storages {
            all += (try? await api.storageContent(node: n, storage: s.storage, content: content)) ?? []
        }
        return all.sorted { $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending }
    }

    private func download(_ a: Appliance) {
        guard let storage = templateStorages.first(where: { $0.storage == "local" })?.storage ?? templateStorages.first?.storage else { return }
        downloading = a.template
        let n = node
        Task {
            let ok = await store.run("Download \(a.template) on \(n)", node: n, privilege: "Datastore.AllocateTemplate on /storage/\(storage)") {
                try await $0.downloadTemplate(node: n, storage: storage, template: a.template)
            }
            downloading = nil
            if ok {
                await loadTemplates(api: store.api, node: n)
                if let new = templates.first(where: { $0.fileName == a.template }) { template = new.volid }
            }
        }
    }

    // MARK: Create

    /// The Proxmox API parameters for the new guest.
    private var params: [String: String] {
        var p: [String: String] = ["vmid": vmid.trimmingCharacters(in: .whitespaces), "cores": String(cores), "memory": String(memoryMB)]
        if startAfter { p["start"] = "1" }
        if onBoot { p["onboot"] = "1" }
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        if isVM {
            if !trimmedName.isEmpty { p["name"] = trimmedName }
            p["ostype"] = osType
            p["scsihw"] = "virtio-scsi-single"
            p["scsi0"] = "\(diskStorage):\(diskGB),iothread=1"
            p["net0"] = "virtio,bridge=\(bridge)"
            p["cpu"] = "x86-64-v2-AES"
            if !iso.isEmpty { p["ide2"] = "\(iso),media=cdrom" }
            p["boot"] = iso.isEmpty ? "order=scsi0;net0" : "order=scsi0;ide2;net0"
            if guestAgent { p["agent"] = "1" }
            if uefi || osType == "win11" {
                p["bios"] = "ovmf"
                p["machine"] = "q35"
                p["efidisk0"] = "\(diskStorage):1,efitype=4m,pre-enrolled-keys=\(osType.hasPrefix("win") ? 1 : 0)"
            }
            if osType == "win11" { p["tpmstate0"] = "\(diskStorage):1,version=v2.0" }
        } else {
            p["ostemplate"] = template
            if !trimmedName.isEmpty { p["hostname"] = trimmedName }
            p["rootfs"] = "\(diskStorage):\(diskGB)"
            p["swap"] = "512"
            p["unprivileged"] = unprivileged ? "1" : "0"
            if nesting { p["features"] = "nesting=1" }
            var net = "name=eth0,bridge=\(bridge)"
            net += dhcp ? ",ip=dhcp" : ",ip=\(ipCIDR.trimmingCharacters(in: .whitespaces))"
            if !dhcp, !gateway.trimmingCharacters(in: .whitespaces).isEmpty { net += ",gw=\(gateway.trimmingCharacters(in: .whitespaces))" }
            p["net0"] = net
            if !password.isEmpty { p["password"] = password }
            let key = sshKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty { p["ssh-public-keys"] = key }
        }
        return p
    }

    private func create() {
        let p = params, n = node, k = kind, storage = diskStorage, net = bridge
        let label = "\(isVM ? "VM" : "CT") \(vmid)\(name.isEmpty ? "" : " (\(name))")"
        dismiss()
        Task {
            await store.run("Create \(label) on \(n)", node: n,
                            privilege: "VM.Allocate on /vms, Datastore.AllocateSpace on /storage/\(storage) and SDN.Use on /sdn/zones/localnetwork/\(net)") {
                try await $0.createGuest(node: n, kind: k, params: p)
            }
        }
    }
}

struct NewGuestRequest: Identifiable {
    var kind: Guest.Kind
    let id = UUID()
}
