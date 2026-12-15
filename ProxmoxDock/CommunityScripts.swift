import Foundation

/// Proxmox VE Helper-Scripts from community-scripts.org.
/// Metadata comes from the site's public PocketBase API (db.community-scripts.org, the same source
/// as the official ProxmoxVE-Local app); scripts live in github.com/community-scripts/ProxmoxVE.
/// The app never runs a script: it copies the official one-line command and opens the node shell.
struct CommunityScript: Identifiable, Hashable, Codable {
    enum Kind: String, Codable, CaseIterable {
        case container = "lxc", vm, hostTool = "pve", addon, turnkey
        var label: String {
            switch self {
            case .container: return "Container"
            case .vm: return "VM"
            case .hostTool: return "Host tool"
            case .addon: return "Add-on"
            case .turnkey: return "TurnKey"
            }
        }
        var icon: String {
            switch self {
            case .container: return "shippingbox"
            case .vm: return "desktopcomputer"
            case .hostTool: return "wrench.and.screwdriver"
            case .addon: return "puzzlepiece.extension"
            case .turnkey: return "key"
            }
        }
    }

    struct Variant: Hashable, Codable {
        var name: String        // "Default", "Alpine"
        var path: String        // e.g. "ct/adguard.sh"
        var cpu: Int?
        var ram: Int?           // MB
        var disk: Int?          // GB
        var os: String?
        var osVersion: String?
    }

    struct Note: Hashable, Codable {
        var text: String
        var type: String        // info, warning, danger
    }

    var slug: String
    var name: String
    var summary: String
    var kind: Kind
    var categories: [String]
    var logo: URL?
    var website: URL?
    var documentation: URL?
    var port: Int?
    var defaultUser: String?
    var defaultPassword: String?
    var notes: [Note]
    var variants: [Variant]
    var arm64: Bool
    var privileged: Bool
    var updated: String?
    /// When the script was added to the catalog ("yyyy-MM-dd")
    var created: String?

    var id: String { slug }

    var createdDate: Date? {
        created.flatMap { Self.day.date(from: $0) }
    }
    /// Added in the last `days` days
    func isNew(days: Int = 30, now: Date = Date()) -> Bool {
        guard let d = createdDate else { return false }
        return now.timeIntervalSince(d) <= Double(days) * 86400
    }
    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static let repoRaw = "https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/"
    static let repoBlob = "https://github.com/community-scripts/ProxmoxVE/blob/main/"

    /// The official one-line install command, exactly as community-scripts.org shows it.
    static func command(for path: String) -> String {
        "bash -c \"$(curl -fsSL \(repoRaw)\(path))\""
    }
    static func sourceURL(for path: String) -> URL? { URL(string: repoBlob + path) }
    static func rawURL(for path: String) -> URL? { URL(string: repoRaw + path) }
    var pageURL: URL? { URL(string: "https://community-scripts.org/scripts/\(slug)") }
}

// MARK: - Decoding the PocketBase records

/// One record of /api/collections/script_scripts/records (expand=type,categories).
private struct PBRecord: Decodable {
    var slug: String
    var name: String
    var description: String?
    var logo: String?
    var website: String?
    var documentation: String?
    var port: Int?
    var default_user: String?
    var default_passwd: String?
    var notes: [PBNote]?
    var install_methods: [PBMethod]?
    var execute_in: [String]?
    var platforms: [String]?
    var architectures: [String]?
    var privileged: Bool?
    var is_dev: Bool?
    var is_disabled: Bool?
    var is_deleted: Bool?
    var script_updated: String?
    var script_created: String?
    var expand: Expand?

    struct Expand: Decodable {
        var type: TypeRef?
        var categories: [Category]?
        struct TypeRef: Decodable { var type: String? }
        struct Category: Decodable { var name: String? }
    }
    struct PBNote: Decodable { var text: String?; var type: String? }
    struct PBMethod: Decodable {
        var type: String?
        var script: String?
        var resources: Resources?
        struct Resources: Decodable {
            var cpu: Int?; var ram: Int?; var hdd: Int?; var os: String?; var version: String?
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: AnyCodingKey.self)
                cpu = c.int("cpu"); ram = c.int("ram"); hdd = c.int("hdd")
                os = c.string("os"); version = c.string("version")
            }
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        slug = c.string("slug") ?? ""
        name = c.string("name") ?? ""
        description = c.string("description")
        logo = c.string("logo")
        website = c.string("website")
        documentation = c.string("documentation")
        port = c.int("port")
        default_user = c.string("default_user")
        default_passwd = c.string("default_passwd")
        notes = try? c.decodeIfPresent([PBNote].self, forKey: AnyCodingKey("notes"))
        install_methods = try? c.decodeIfPresent([PBMethod].self, forKey: AnyCodingKey("install_methods"))
        execute_in = try? c.decodeIfPresent([String].self, forKey: AnyCodingKey("execute_in"))
        platforms = try? c.decodeIfPresent([String].self, forKey: AnyCodingKey("platforms"))
        architectures = try? c.decodeIfPresent([String].self, forKey: AnyCodingKey("architectures"))
        privileged = c.bool("privileged")
        is_dev = c.bool("is_dev")
        is_disabled = c.bool("is_disabled")
        is_deleted = c.bool("is_deleted")
        script_updated = c.string("script_updated")
        script_created = c.string("script_created")
        expand = try? c.decodeIfPresent(Expand.self, forKey: AnyCodingKey("expand"))
    }
}

private struct PBPage: Decodable {
    var page: Int
    var totalPages: Int
    var items: [PBRecord]
}

extension CommunityScript {
    /// Default script path for a type when the record doesn't name one.
    static func defaultPath(kind: Kind, slug: String) -> String {
        switch kind {
        case .container: return "ct/\(slug).sh"
        case .vm: return "vm/\(slug).sh"
        case .hostTool: return "tools/pve/\(slug).sh"
        case .addon: return "tools/addon/\(slug).sh"
        case .turnkey: return "turnkey/turnkey.sh"
        }
    }

    /// Builds a script that runs from a Proxmox VE node shell, or nil for anything else:
    /// deleted, disabled or in-development scripts, other platforms (Incus), add-ons that run inside
    /// a container or VM, and tools for other Proxmox products (PBS, PMG, PDM).
    fileprivate init?(_ r: PBRecord) {
        guard !r.slug.isEmpty, r.is_deleted != true, r.is_disabled != true, r.is_dev != true else { return nil }
        if let p = r.platforms, !p.isEmpty, !p.contains("pve") { return nil }
        guard let kind = Kind(rawValue: r.expand?.type?.type ?? "") else { return nil }
        let runsIn = r.execute_in ?? []
        switch kind {
        case .container, .vm, .turnkey:
            break   // these always run from the node shell, whatever execute_in says
        case .hostTool, .addon:
            guard runsIn.isEmpty || runsIn.contains("pve") else { return nil }
        }

        var variants: [Variant] = []
        for m in r.install_methods ?? [] {
            let isDefault = (m.type ?? "default") == "default"
            // Variants other than the default only count when the record names their own file
            guard isDefault || (m.script?.isEmpty == false) else { continue }
            let path = (m.script?.isEmpty == false ? m.script! : Self.defaultPath(kind: kind, slug: r.slug))
            guard !variants.contains(where: { $0.path == path }) else { continue }
            variants.append(Variant(name: isDefault ? "Default" : (m.type ?? "Variant").capitalized, path: path,
                                    cpu: m.resources?.cpu, ram: m.resources?.ram, disk: m.resources?.hdd,
                                    os: m.resources?.os, osVersion: m.resources?.version))
        }
        if variants.isEmpty {
            variants = [Variant(name: "Default", path: Self.defaultPath(kind: kind, slug: r.slug))]
        }

        slug = r.slug
        name = r.name.isEmpty ? r.slug : r.name
        summary = r.description ?? ""
        self.kind = kind
        categories = (r.expand?.categories ?? []).compactMap(\.name).sorted()
        logo = r.logo.flatMap(URL.init(string:))
        website = r.website.flatMap { $0.isEmpty ? nil : URL(string: $0) }
        documentation = r.documentation.flatMap { $0.isEmpty ? nil : URL(string: $0) }
        port = (r.port ?? 0) > 0 ? r.port : nil
        defaultUser = (r.default_user ?? "").isEmpty ? nil : r.default_user
        defaultPassword = (r.default_passwd ?? "").isEmpty ? nil : r.default_passwd
        notes = (r.notes ?? []).compactMap { n in n.text.map { Note(text: $0, type: n.type ?? "info") } }
        self.variants = variants
        arm64 = (r.architectures ?? []).contains("arm64")
        privileged = r.privileged ?? false
        updated = r.script_updated.map { String($0.prefix(10)) }
        created = r.script_created.map { String($0.prefix(10)) }
    }
}

// MARK: - Catalog

enum CommunityScriptsError: LocalizedError {
    case http(Int)
    var errorDescription: String? {
        switch self {
        case .http(let code): return "community-scripts.org returned HTTP \(code). Try again later."
        }
    }
}

struct CommunityCatalog: Codable {
    var scripts: [CommunityScript]
    var fetched: Date
    var categories: [String] { Array(Set(scripts.flatMap(\.categories))).sorted() }

    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 30
        return URLSession(configuration: cfg)
    }()

    /// Downloads every record (500 per page) and keeps the scripts runnable from a node shell.
    static func download() async throws -> CommunityCatalog {
        var scripts: [CommunityScript] = []
        var page = 1
        var totalPages = 1
        repeat {
            var comps = URLComponents(string: "https://db.community-scripts.org/api/collections/script_scripts/records")!
            comps.queryItems = [
                URLQueryItem(name: "page", value: String(page)),
                URLQueryItem(name: "perPage", value: "500"),
                URLQueryItem(name: "sort", value: "name"),
                URLQueryItem(name: "expand", value: "type,categories"),
            ]
            var req = URLRequest(url: comps.url!)
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else { throw CommunityScriptsError.http(code) }
            let decoded = try JSONDecoder().decode(PBPage.self, from: data)
            scripts += decoded.items.compactMap(CommunityScript.init)
            totalPages = decoded.totalPages
            page += 1
        } while page <= totalPages && page <= 20
        return CommunityCatalog(scripts: scripts.sorted { $0.name.lowercased() < $1.name.lowercased() }, fetched: Date())
    }

    /// Whether the script file is in the repository (HEAD on the raw URL).
    static func exists(_ path: String) async -> Bool? {
        guard let url = CommunityScript.rawURL(for: path) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        guard let (_, resp) = try? await session.data(for: req), let http = resp as? HTTPURLResponse else { return nil }
        return http.statusCode == 200
    }

    // Cache in Application Support (sandbox container), refreshed once a day
    private static var cacheURL: URL? {
        guard let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("community-scripts.json")
    }

    static func cached() -> CommunityCatalog? {
        guard let url = cacheURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(CommunityCatalog.self, from: data)
    }

    func save() {
        guard let url = Self.cacheURL, let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// A day old, or saved by a version that didn't keep the creation dates
    var isStale: Bool { Date().timeIntervalSince(fetched) > 24 * 3600 || !scripts.contains { $0.created != nil } }
}
