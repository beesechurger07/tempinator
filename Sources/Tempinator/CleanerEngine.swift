import Foundation

enum CleanAction {
    case trashURL(URL)
    case brewCleanup
    case uvCacheClean
}

struct CleanableItem: Identifiable {
    let id = UUID()
    let title: String
    let subtitle: String
    let bytes: UInt64
    let action: CleanAction
    var selected: Bool
}

struct CleanCategory: Identifiable {
    let id: String
    let code: String
    let title: String
    let description: String
    let warning: String?
    let isSafeDefault: Bool
    var items: [CleanableItem]

    var totalBytes: UInt64 { items.reduce(0) { $0 + $1.bytes } }
    var selectedBytes: UInt64 { items.filter(\.selected).reduce(0) { $0 + $1.bytes } }
    var anySelected: Bool { items.contains(where: \.selected) }
}

struct CleanResult {
    let freedBytes: UInt64
    let movedToTrashCount: Int
    let cliCleanedCount: Int
    let skippedNotes: [String]
}

enum CleanerEngine {
    static func scan() -> [CleanCategory] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let fm = FileManager.default
        let now = Date()
        var categories: [CleanCategory] = []

        // 1. Orphaned SwiftUI filePromises (> 7 days)
        do {
            var items: [CleanableItem] = []
            let cachesURL = home.appendingPathComponent("Library/Caches")
            let entries = (try? fm.contentsOfDirectory(at: cachesURL, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            for url in entries where url.lastPathComponent.hasPrefix("com.apple.SwiftUI.filePromises-") {
                let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                if now.timeIntervalSince(mod) > 7 * 86400 {
                    let sz = directorySize(url)
                    if sz > 0 {
                        items.append(CleanableItem(
                            title: url.lastPathComponent,
                            subtitle: L.t("Stale >7d · \(ageString(from: mod, now: now))", "Älter als 7 Tage · \(ageString(from: mod, now: now))"),
                            bytes: sz,
                            action: .trashURL(url),
                            selected: true
                        ))
                    }
                }
            }
            categories.append(CleanCategory(
                id: "swiftui-promises",
                code: "TMP::SWIFTUI",
                title: L.t("Orphaned SwiftUI Temp Copies", "Verwaiste SwiftUI-Temp-Kopien"),
                description: L.t("Drag-and-drop temp files in ~/Library/Caches older than 7 days.", "Drag-&-Drop-Temp-Kopien in ~/Library/Caches älter als 7 Tage."),
                warning: nil,
                isSafeDefault: true,
                items: items.sorted { $0.bytes > $1.bytes }
            ))
        }

        // 2. Old app updater downloads (*-updater)
        do {
            var items: [CleanableItem] = []
            let cachesURL = home.appendingPathComponent("Library/Caches")
            let entries = (try? fm.contentsOfDirectory(at: cachesURL, includingPropertiesForKeys: nil)) ?? []
            for url in entries where url.lastPathComponent.hasSuffix("-updater") {
                let sz = directorySize(url)
                if sz > 1_048_576 {
                    items.append(CleanableItem(
                        title: url.lastPathComponent,
                        subtitle: url.path.replacingOccurrences(of: home.path, with: "~"),
                        bytes: sz,
                        action: .trashURL(url),
                        selected: true
                    ))
                }
            }
            categories.append(CleanCategory(
                id: "updaters",
                code: "PKG::UPDATERS",
                title: L.t("Stale App Updater Downloads", "Alte App-Updater-Downloads"),
                description: L.t("Cached Electron / desktop app update installers.", "Heruntergeladene Installer-Pakete von Desktop-Apps."),
                warning: nil,
                isSafeDefault: true,
                items: items.sorted { $0.bytes > $1.bytes }
            ))
        }

        // 3. Developer & Package Manager Caches
        do {
            var items: [CleanableItem] = []
            let brewCache = home.appendingPathComponent("Library/Caches/Homebrew")
            let brewSz = directorySize(brewCache)
            if brewSz > 20 * 1_048_576 && fm.isExecutableFile(atPath: "/opt/homebrew/bin/brew") {
                items.append(CleanableItem(
                    title: "Homebrew Cache",
                    subtitle: "brew cleanup --prune=all -s",
                    bytes: brewSz,
                    action: .brewCleanup,
                    selected: true
                ))
            }

            let uvCache = home.appendingPathComponent(".cache/uv")
            let uvSz = directorySize(uvCache)
            if uvSz > 50 * 1_048_576 {
                let hasUV = fm.isExecutableFile(atPath: "/opt/homebrew/bin/uv") || fm.isExecutableFile(atPath: home.appendingPathComponent(".local/bin/uv").path)
                items.append(CleanableItem(
                    title: "uv Python Cache",
                    subtitle: hasUV ? "uv cache clean" : "~/.cache/uv",
                    bytes: uvSz,
                    action: hasUV ? .uvCacheClean : .trashURL(uvCache),
                    selected: true
                ))
            }

            let pkgPaths: [(String, String)] = [
                ("npm Cache", ".npm/_cacache"),
                ("npx Cache", ".npm/_npx"),
                ("Bun Cache", ".bun/install/cache"),
                ("pip Cache", "Library/Caches/pip"),
                ("Cargo Registry Cache", ".cargo/registry/cache"),
            ]
            for (label, rel) in pkgPaths {
                let u = home.appendingPathComponent(rel)
                let sz = directorySize(u)
                if sz > 5 * 1_048_576 {
                    items.append(CleanableItem(
                        title: label,
                        subtitle: "~/" + rel,
                        bytes: sz,
                        action: .trashURL(u),
                        selected: true
                    ))
                }
            }

            categories.append(CleanCategory(
                id: "dev-caches",
                code: "DEV::CACHES",
                title: L.t("Package & Dev Caches", "Paket- & Entwickler-Caches"),
                description: L.t("Homebrew, uv, npm, Bun, pip, Cargo — safely re-downloaded if needed.", "Homebrew, uv, npm, Bun, pip, Cargo — werden bei Bedarf neu geladen."),
                warning: nil,
                isSafeDefault: true,
                items: items.sorted { $0.bytes > $1.bytes }
            ))
        }

        // 4. Old Logs (> 14 days) & Crash Reports
        do {
            var items: [CleanableItem] = []
            let logsDir = home.appendingPathComponent("Library/Logs")
            let logEntries = (try? fm.contentsOfDirectory(at: logsDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            for url in logEntries {
                let name = url.lastPathComponent
                if name == "DiagnosticReports" { continue }
                let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? now
                if now.timeIntervalSince(mod) > 14 * 86400 {
                    let sz = directorySize(url)
                    if sz > 512 * 1024 {
                        items.append(CleanableItem(
                            title: name,
                            subtitle: "Log · \(ageString(from: mod, now: now))",
                            bytes: sz,
                            action: .trashURL(url),
                            selected: true
                        ))
                    }
                }
            }
            let diagDir = logsDir.appendingPathComponent("DiagnosticReports")
            let diagEntries = (try? fm.contentsOfDirectory(at: diagDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            for url in diagEntries {
                let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? now
                if now.timeIntervalSince(mod) > 14 * 86400 {
                    let sz = directorySize(url)
                    if sz > 64 * 1024 {
                        items.append(CleanableItem(
                            title: url.lastPathComponent,
                            subtitle: "Crash · \(ageString(from: mod, now: now))",
                            bytes: sz,
                            action: .trashURL(url),
                            selected: true
                        ))
                    }
                }
            }
            categories.append(CleanCategory(
                id: "logs",
                code: "LOG::STALE",
                title: L.t("Old Logs & Crash Reports", "Alte Logs & Crash-Reports"),
                description: L.t("Logs and crash dumps in ~/Library/Logs older than 14 days.", "Protokolle und Absturzberichte in ~/Library/Logs älter als 14 Tage."),
                warning: nil,
                isSafeDefault: true,
                items: items.sorted { $0.bytes > $1.bytes }
            ))
        }

        // 5. Notion Offline Cache (only safe when Notion is closed)
        do {
            var items: [CleanableItem] = []
            let notionRunning = !SystemCollector.runCommand("/usr/bin/pgrep", ["-ix", "Notion"]).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let base = home.appendingPathComponent("Library/Application Support/Notion/Partitions/notion")
            for sub in ["Service Worker", "Cache"] {
                let u = base.appendingPathComponent(sub)
                let sz = directorySize(u)
                if sz > 100 * 1_048_576 {
                    items.append(CleanableItem(
                        title: "Notion \(sub)",
                        subtitle: notionRunning
                            ? L.t("Quit Notion first (currently running)", "Notion erst schließen (aktuell offen)")
                            : L.t("Cloud-backed · Login & cookies stay intact", "Daten in Cloud · Login & Cookies bleiben"),
                        bytes: sz,
                        action: .trashURL(u),
                        selected: !notionRunning && sz > 500 * 1_048_576
                    ))
                }
            }
            categories.append(CleanCategory(
                id: "notion-cache",
                code: "APP::NOTION",
                title: L.t("Notion Offline Cache", "Notion Offline-Cache"),
                description: L.t("Service Worker & Cache — keeps your Notion login intact.", "Service Worker & Cache — dein Login bleibt erhalten."),
                warning: notionRunning ? L.t("WARN: Notion is open — quit before purging", "HINWEIS: Notion läuft gerade — erst beenden") : nil,
                isSafeDefault: true,
                items: items
            ))
        }

        // 6. Xcode DerivedData
        do {
            var items: [CleanableItem] = []
            let dd = home.appendingPathComponent("Library/Developer/Xcode/DerivedData")
            let entries = (try? fm.contentsOfDirectory(at: dd, includingPropertiesForKeys: nil)) ?? []
            for url in entries where url.lastPathComponent != "ModuleCache.noindex" {
                let sz = directorySize(url)
                if sz > 20 * 1_048_576 {
                    items.append(CleanableItem(
                        title: url.lastPathComponent,
                        subtitle: "Xcode DerivedData",
                        bytes: sz,
                        action: .trashURL(url),
                        selected: true
                    ))
                }
            }
            categories.append(CleanCategory(
                id: "xcode-dd",
                code: "DEV::XCODE",
                title: "Xcode DerivedData",
                description: L.t("Temporary Xcode build artifacts.", "Temporäre Xcode-Build-Artefakte."),
                warning: nil,
                isSafeDefault: true,
                items: items.sorted { $0.bytes > $1.bytes }
            ))
        }

        // 7. OPTIONAL: Old Installers in ~/Downloads (.dmg, .pkg > 7 days)
        do {
            var items: [CleanableItem] = []
            let dl = home.appendingPathComponent("Downloads")
            let entries = (try? fm.contentsOfDirectory(at: dl, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            for url in entries {
                let ext = url.pathExtension.lowercased()
                guard ext == "dmg" || ext == "pkg" else { continue }
                let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? now
                if now.timeIntervalSince(mod) > 7 * 86400 {
                    let sz = directorySize(url)
                    if sz > 0 {
                        items.append(CleanableItem(
                            title: url.lastPathComponent,
                            subtitle: "~/Downloads · \(ageString(from: mod, now: now))",
                            bytes: sz,
                            action: .trashURL(url),
                            selected: false
                        ))
                    }
                }
            }
            categories.append(CleanCategory(
                id: "old-installers",
                code: "OPT::DMG_PKG",
                title: L.t("Old Installers in Downloads", "Alte Installer in Downloads"),
                description: L.t(".dmg and .pkg files older than 7 days.", ".dmg- und .pkg-Dateien älter als 7 Tage."),
                warning: L.t("OPTIONAL — verify filenames before checking", "OPTIONAL — Dateinamen vorher kurz prüfen"),
                isSafeDefault: false,
                items: items.sorted { $0.bytes > $1.bytes }
            ))
        }

        // 8. OPTIONAL: Spotify Cache
        do {
            var items: [CleanableItem] = []
            let sp = home.appendingPathComponent("Library/Caches/com.spotify.client")
            let sz = directorySize(sp)
            if sz > 100 * 1_048_576 {
                items.append(CleanableItem(
                    title: "Spotify Streaming Cache",
                    subtitle: "~/Library/Caches/com.spotify.client",
                    bytes: sz,
                    action: .trashURL(sp),
                    selected: false
                ))
            }
            categories.append(CleanCategory(
                id: "spotify-cache",
                code: "OPT::SPOTIFY",
                title: L.t("Spotify Cache", "Spotify-Cache"),
                description: L.t("Cached audio chunks and artwork.", "Zwischengespeicherte Songs und Cover."),
                warning: L.t("OPTIONAL — offline songs will re-download (quit Spotify first)", "OPTIONAL — Offline-Songs laden neu (Spotify vorher schließen)"),
                isSafeDefault: false,
                items: items
            ))
        }

        // 9. OPTIONAL: Browser Caches
        do {
            var items: [CleanableItem] = []
            let chromeCache = home.appendingPathComponent("Library/Caches/Google/Chrome")
            let cSz = directorySize(chromeCache)
            if cSz > 50 * 1_048_576 {
                items.append(CleanableItem(
                    title: "Google Chrome Cache",
                    subtitle: L.t("Cache only (passwords, tabs & history untouched)", "Nur Cache (Passwörter, Tabs & Verlauf bleiben)"),
                    bytes: cSz,
                    action: .trashURL(chromeCache),
                    selected: false
                ))
            }
            let ffCache = home.appendingPathComponent("Library/Caches/Firefox")
            let fSz = directorySize(ffCache)
            if fSz > 50 * 1_048_576 {
                items.append(CleanableItem(
                    title: "Firefox Cache",
                    subtitle: L.t("Cache only (passwords, tabs & history untouched)", "Nur Cache (Passwörter, Tabs & Verlauf bleiben)"),
                    bytes: fSz,
                    action: .trashURL(ffCache),
                    selected: false
                ))
            }
            categories.append(CleanCategory(
                id: "browser-caches",
                code: "OPT::BROWSER",
                title: L.t("Browser Caches", "Browser-Caches"),
                description: L.t("Temporary web assets for Chrome and Firefox.", "Temporäre Web-Dateien von Chrome und Firefox."),
                warning: L.t("OPTIONAL — sites reload assets once on next visit", "OPTIONAL — Webseiten laden beim nächsten Besuch kurz neu"),
                isSafeDefault: false,
                items: items
            ))
        }

        // 10. OPTIONAL: Orphaned Application Support folders (general macOS scanner)
        do {
            let items = scanOrphanedAppSupport(home: home)
            categories.append(CleanCategory(
                id: "orphans",
                code: "OPT::ORPHANS",
                title: L.t("Possible App Leftovers", "Mögliche App-Reste"),
                description: L.t("Folders >= 10 MB in ~/Library/Application Support without a matching installed app.", "Ordner >= 10 MB in ~/Library/Application Support ohne passende installierte App."),
                warning: L.t("OPTIONAL — inspect every folder before checking", "OPTIONAL — jeden Ordner einzeln prüfen vor dem Anhaken"),
                isSafeDefault: false,
                items: items
            ))
        }

        return categories
    }

    static func clean(categories: [CleanCategory]) -> CleanResult {
        let fm = FileManager.default
        var freed: UInt64 = 0
        var trashed = 0
        var cliCount = 0
        var notes: [String] = []

        for cat in categories {
            if cat.id == "notion-cache" {
                let running = !SystemCollector.runCommand("/usr/bin/pgrep", ["-ix", "Notion"]).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if running && cat.anySelected {
                    notes.append(L.t("Notion is running — skipped Notion cache.", "Notion war offen — Notion-Cache übersprungen."))
                    continue
                }
            }
            for item in cat.items where item.selected {
                switch item.action {
                case .trashURL(let url):
                    guard fm.fileExists(atPath: url.path) else { continue }
                    do {
                        try fm.trashItem(at: url, resultingItemURL: nil)
                        freed += item.bytes
                        trashed += 1
                    } catch {
                        notes.append("\(item.title): \(error.localizedDescription)")
                    }
                case .brewCleanup:
                    let cacheURL = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/Homebrew")
                    let before = directorySize(cacheURL)
                    _ = SystemCollector.runCommand("/opt/homebrew/bin/brew", ["cleanup", "--prune=all", "-s"])
                    let after = directorySize(cacheURL)
                    if before > after { freed += (before - after) }
                    cliCount += 1
                case .uvCacheClean:
                    let cacheURL = fm.homeDirectoryForCurrentUser.appendingPathComponent(".cache/uv")
                    let before = directorySize(cacheURL)
                    let uvPath = fm.isExecutableFile(atPath: "/opt/homebrew/bin/uv")
                        ? "/opt/homebrew/bin/uv"
                        : fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/uv").path
                    _ = SystemCollector.runCommand(uvPath, ["cache", "clean"])
                    let after = directorySize(cacheURL)
                    if before > after { freed += (before - after) }
                    cliCount += 1
                }
            }
        }
        return CleanResult(freedBytes: freed, movedToTrashCount: trashed, cliCleanedCount: cliCount, skippedNotes: notes)
    }

    // MARK: General macOS Orphaned App Support Scanner (zero personal hardcoding)

    private static let macOSSystemSupportNames: Set<String> = [
        "addressbook", "animoji", "apple", "askpermission", "audiocomponentregistrar",
        "biome", "blastdoor", "caches", "callhistorydb", "callhistorytransactions",
        "cef", "clouddocs", "coredata", "corefollowup", "coreservices", "crashreporter",
        "default", "developer", "differentialprivacy", "dock", "facetime", "fileprovider",
        "google", "homebrew", "icdd", "icloud", "ilifeassetmanagement", "jetbrains",
        "knowledge", "microsoft", "mobilesync", "mozilla", "node", "npm", "pip",
        "privatecloudcompute", "proactiveeventtracker", "python", "safari", "siri",
        "spotlight", "syncservices", "tips", "translation", "uv", "xcode",
    ]

    private static let protectedKeywords: [String] = [
        "backup", "vault", "archive", "models", "sync",
    ]

    private static func scanOrphanedAppSupport(home: URL) -> [CleanableItem] {
        let fm = FileManager.default
        var installedNormalized = Set<String>()

        func registerToken(_ raw: String) {
            let n = normalize(raw)
            if n.count >= 3 { installedNormalized.insert(n) }
        }

        func inspectAppBundle(_ appURL: URL) {
            let stem = appURL.deletingPathExtension().lastPathComponent
            registerToken(stem)
            let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
            if let data = try? Data(contentsOf: plistURL),
               let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
                if let name = dict["CFBundleName"] as? String { registerToken(name) }
                if let disp = dict["CFBundleDisplayName"] as? String { registerToken(disp) }
                if let bid = dict["CFBundleIdentifier"] as? String {
                    for seg in bid.split(separator: ".") where seg.count >= 4 {
                        let s = String(seg)
                        if s.lowercased() != "apple" && s.lowercased() != "desktop" && s.lowercased() != "macos" {
                            registerToken(s)
                        }
                    }
                }
            }
        }

        // Match against installed .app bundles (up to 2 levels deep, e.g. /Applications/DaVinci Resolve/*.app)
        let appRoots = ["/Applications", home.appendingPathComponent("Applications").path, "/System/Applications"]
        for root in appRoots {
            let rootURL = URL(fileURLWithPath: root)
            let level1 = (try? fm.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
            for entry in level1 {
                if entry.pathExtension == "app" {
                    inspectAppBundle(entry)
                } else if (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    let level2 = (try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil)) ?? []
                    for sub in level2 where sub.pathExtension == "app" {
                        inspectAppBundle(sub)
                    }
                }
            }
        }
        // Also match against local CLI helpers in ~/.local/bin and LaunchAgents
        for dir in [home.appendingPathComponent(".local/bin").path, home.appendingPathComponent("Library/LaunchAgents").path] {
            let urls = (try? fm.contentsOfDirectory(atPath: dir)) ?? []
            for entry in urls {
                let stem = entry.hasSuffix(".plist") ? String(entry.dropLast(6)) : entry
                registerToken(stem)
            }
        }

        let appSup = home.appendingPathComponent("Library/Application Support")
        let entries = (try? fm.contentsOfDirectory(at: appSup, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        var items: [CleanableItem] = []

        for url in entries {
            let name = url.lastPathComponent
            let lower = name.lowercased()
            if name.hasPrefix(".") || lower.hasPrefix("com.apple.") || macOSSystemSupportNames.contains(lower) {
                continue
            }
            if protectedKeywords.contains(where: { lower.contains($0) }) {
                continue
            }
            let norm = normalize(name)
            guard norm.count >= 3 else { continue }
            if installedNormalized.contains(where: { $0.contains(norm) || norm.contains($0) }) {
                continue
            }
            let sz = directorySize(url)
            if sz >= 10 * 1_048_576 {
                let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
                items.append(CleanableItem(
                    title: name,
                    subtitle: "~/Library/Application Support/\(name) · \(ageString(from: mod, now: Date()))",
                    bytes: sz,
                    action: .trashURL(url),
                    selected: false
                ))
            }
        }
        return items.sorted { $0.bytes > $1.bytes }
    }

    private static func normalize(_ s: String) -> String {
        s.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    static func directorySize(_ url: URL) -> UInt64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            let vals = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey])
            return UInt64(vals?.totalFileAllocatedSize ?? vals?.fileAllocatedSize ?? vals?.fileSize ?? 0)
        }
        var total: UInt64 = 0
        guard let en = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles],
            errorHandler: { _, _ in true }
        ) else { return 0 }
        for case let fileURL as URL in en {
            guard let vals = try? fileURL.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey]),
                  vals.isRegularFile == true else { continue }
            total += UInt64(vals.totalFileAllocatedSize ?? vals.fileAllocatedSize ?? 0)
        }
        return total
    }

    private static func ageString(from date: Date, now: Date) -> String {
        let days = max(0, Int(now.timeIntervalSince(date) / 86400))
        if days == 0 { return L.t("today", "heute") }
        if days == 1 { return L.t("1d ago", "vor 1 Tag") }
        return L.t("\(days)d ago", "vor \(days) Tagen")
    }
}
