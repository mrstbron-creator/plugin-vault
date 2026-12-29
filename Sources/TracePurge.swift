import Cocoa

// MARK: - Следы

struct TraceItem {
    let path: String
    let kind: String
    let bytes: Int64
    let isSystem: Bool
    let action: String   // trash | admin | history | ls | forget | report
    let note: String?

    var sizeText: String {
        if bytes >= 1_073_741_824 { return String(format: "%.1f ГБ", Double(bytes) / 1_073_741_824) }
        if bytes >= 1_048_576 { return String(format: "%.1f МБ", Double(bytes) / 1_048_576) }
        if bytes >= 1024 { return "\(bytes / 1024) КБ" }
        return "\(bytes) Б"
    }
}

// MARK: - Поиск следов по производителю

enum TraceFinder {

    static let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/"
        + "LaunchServices.framework/Support/lsregister"

    private static let userRoots: [(String, String)] = [
        ("~/Library/Application Support", "Данные"),
        ("~/Library/Caches", "Кэш"),
        ("~/Library/Preferences", "Настройки"),
        ("~/Library/Preferences/ByHost", "Настройки"),
        ("~/Library/Containers", "Контейнер"),
        ("~/Library/Group Containers", "Общий контейнер"),
        ("~/Library/Saved Application State", "Состояние окон"),
        ("~/Library/Application Scripts", "Сценарии"),
        ("~/Library/HTTPStorages", "Сетевое хранилище"),
        ("~/Library/WebKit", "WebKit"),
        ("~/Library/Cookies", "Cookie"),
        ("~/Library/Logs", "Журнал"),
        ("~/Library/Logs/DiagnosticReports", "Отчёт о сбое"),
        ("~/Library/LaunchAgents", "Автозапуск"),
        ("~/Library/Audio/Plug-Ins", "Плагин"),
        ("~/Library/Audio/Presets", "Пресеты"),
        ("~/Library/Services", "Служба"),
        ("~/Library/QuickLook", "QuickLook"),
        ("~/Library/Spotlight", "Spotlight"),
        ("~/Library/PreferencePanes", "Панель настроек"),
        ("~/Library/Input Methods", "Метод ввода"),
        ("~/.config", "Конфигурация"),
        ("~/.cache", "Кэш"),
        ("~/.local/share", "Данные")
    ]

    private static let systemRoots: [(String, String)] = [
        ("/Library/Application Support", "Данные"),
        ("/Library/Caches", "Кэш"),
        ("/Library/Preferences", "Настройки"),
        ("/Library/Logs", "Журнал"),
        ("/Library/LaunchAgents", "Автозапуск"),
        ("/Library/LaunchDaemons", "Служба"),
        ("/Library/PrivilegedHelperTools", "Вспомогательная служба"),
        ("/Library/Audio/Plug-Ins", "Плагин"),
        ("/Library/Receipts", "Квитанция"),
        ("/var/db/receipts", "Квитанция"),
        ("/Library/Application Support/Avid/Audio/Plug-Ins", "Плагин AAX"),
        ("/Applications", "Приложение"),
        ("/Users/Shared", "Общие файлы")
    ]

    private static let historyFiles = ["~/.zsh_history", "~/.bash_history"]
    private static let historyGlobs = ["~/.zsh_sessions/*.history"]
    private static let installerDirs = ["~/Downloads", "~/Desktop", "~/Documents"]
    private static let dsStoreDirs = ["~/Desktop", "~/Documents", "~/Downloads", "/Applications", "/Library"]

    static func find(vendor: String, plugins: [Plugin], includeHistory: Bool = false) -> [TraceItem] {
        let m = Matcher(vendor: vendor, plugins: plugins)
        var items: [TraceItem] = []
        var seen = Set<String>()

        func add(_ path: String, _ kind: String, _ action: String, _ note: String? = nil) {
            guard seen.insert(path).inserted else { return }
            let system = path.hasPrefix("/Library") || path.hasPrefix("/private/var")
                || path.hasPrefix("/var/db") || path.hasPrefix("/Applications")
            items.append(TraceItem(path: path, kind: kind, bytes: size(path),
                                   isSystem: system, action: action, note: note))
        }

        // 1. Сами плагины: выбранные файлы, их ссылки и копии в хранилище.
        for p in plugins {
            if !p.path.isEmpty {
                add(p.path, "Плагин", p.path.hasPrefix("/Library") ? "admin" : "trash", "выбранный плагин")
            }
            if p.link != "-", p.link != p.path, FileManager.default.fileExists(atPath: p.link) {
                add(p.link, "Копия на диске", "trash", "ссылка на выбранный плагин")
            }
        }

        // 2. Каталоги приложений и данных.
        let roots = userRoots + systemRoots
        for (raw, kind) in roots {
            let root = expand(raw)
            for entry in entries(root) {
                let path = root + "/" + entry
                guard let why = m.matchReason(entry) else { continue }
                if path.hasSuffix(".app") {
                    add(path, "Приложение", systemRoots.contains { $0.0 == raw } ? "admin" : "trash", why)
                } else {
                    add(path, kind, path.hasPrefix("/Library") || path.hasPrefix("/var/db") ? "admin" : "trash", why)
                }
            }
        }

        // 3. Активация: plist-файлы с ключом ключа/лицензии внутри каталогов производителя.
        for base in ["~/Library/Application Support", "/Library/Application Support"] {
            let root = expand(base)
            for entry in entries(root) where m.matches(entry) {
                let why = m.matchReason(entry) ?? "совпадение"
                let dir = root + "/" + entry
                for file in entries(dir) where file.hasSuffix(".plist") {
                    let p = dir + "/" + file
                    if isActivationPlist(p) {
                        add(p, "Активация", p.hasPrefix("/Library") ? "admin" : "trash",
                            "ключ лицензии · \(why)")
                    }
                }
            }
        }

        // 3b. Активация внутри папок производителя в /Applications.
        for appRoot in ["/Applications", NSHomeDirectory() + "/Applications"] {
            for entry in entries(appRoot) where m.matches(entry) {
                let why = m.matchReason(entry) ?? "совпадение"
                let vendorDir = appRoot + "/" + entry
                var configDirs = [vendorDir + "/Configs"]
                for product in entries(vendorDir) {
                    configDirs.append(vendorDir + "/" + product + "/Configs")
                }
                for configDir in configDirs {
                    for file in entries(configDir) where file.hasSuffix(".plist") {
                        let p = configDir + "/" + file
                        if isActivationPlist(p) {
                            add(p, "Активация", "admin", "ключ лицензии · \(why)")
                        }
                    }
                }
            }
        }

        // 4. Квитанции пакетов.
        for pkg in pkgutilPackages() where m.matches(pkg) {
            let why = m.matchReason(pkg) ?? "совпадение"
            let plist = "/var/db/receipts/\(pkg).plist"
            if FileManager.default.fileExists(atPath: plist) {
                add(plist, "Квитанция", "forget", "пакет \(pkg) · \(why)")
            } else {
                add("pkgutil:\(pkg)", "Квитанция", "forget", "пакет \(pkg) · \(why)")
            }
        }
        for entry in entries("/var/db/receipts") where m.matches(entry) {
            if let why = m.matchReason(entry) {
                add("/var/db/receipts/" + entry, "Квитанция", "forget", why)
            }
        }

        // 5. LaunchServices.
        for record in launchServices() {
            let candidates = [record.identifier, record.bundleID,
                              record.path.isEmpty ? "" : (record.path as NSString).lastPathComponent]
            guard let why = candidates.compactMap({ m.matchReason($0) }).first else { continue }
            if !record.path.isEmpty {
                add(record.path, "Регистрация", "ls", "запись LaunchServices · \(why)")
            }
        }

        // 6. История shell — только по явному запросу.
        if includeHistory {
            for path in historyFiles.map(expand) + expandHistoryGlobs() {
                guard let text = textFile(path) else { continue }
                let count = text.components(separatedBy: "\n").filter { m.matches($0) }.count
                guard count > 0 else { continue }
                add(path, "История", "history", "\(count) строк(и)")
            }
        }

        // 7. .DS_Store.
        for raw in dsStoreDirs {
            let file = expand(raw) + "/.DS_Store"
            guard FileManager.default.fileExists(atPath: file) else { continue }
            if dsStoreMentions(file, m) { add(file, "Метаданные Finder", "trash") }
        }

        // 8. Установщики.
        for raw in installerDirs {
            let dir = expand(raw)
            for entry in entries(dir) {
                let lower = entry.lowercased()
                guard [".dmg", ".pkg", ".zip", ".iso", ".xip"].contains(where: lower.hasSuffix),
                      let why = m.matchReason(entry) else { continue }
                add(dir + "/" + entry, "Установщик", "trash", why)
            }
        }
        for volume in mountedVolumes() {
            for path in findFiles(volume, extensions: ["dmg", "pkg", "zip", "iso", "xip"], depth: 3) {
                guard let why = m.matchReason((path as NSString).lastPathComponent) else { continue }
                add(path, "Установщик", "trash", "на томе \(volume) · \(why)")
            }
        }

        // 9. Записи Keychain — только показать, не удалять автоматически.
        for probe in [vendor] + plugins.map({ $0.bundleID }).filter({ !$0.isEmpty }) {
            if keychainHas(probe) {
                add("keychain:\(probe)", "Keychain", "report", "только показан, не удаляется")
            }
        }

        return items.sorted { lhs, rhs in
            if lhs.kind != rhs.kind { return lhs.kind < rhs.kind }
            return lhs.bytes > rhs.bytes
        }
    }

    // MARK: сопоставление

    struct Matcher {
        let vendor: String
        let vendorForms: [String]
        let names: [String]
        let ids: [String]

        init(vendor: String, plugins: [Plugin]) {
            self.vendor = vendor
            var forms = Set<String>()
            func addForm(_ value: String) {
                let n = Self.norm(value)
                if n.count >= 4 { forms.insert(n) }
            }
            addForm(vendor)
            var stripped = vendor
            for suffix in [" Co.", " Co", " Inc.", " Inc", " Ltd.", " Ltd", " LLC",
                           " GmbH", " Corp.", " Corporation", " Software", " Audio"] {
                if stripped.hasSuffix(suffix) {
                    stripped = String(stripped.dropLast(suffix.count))
                }
            }
            addForm(stripped)
            for form in forms where form.contains(" ") {
                addForm(form.replacingOccurrences(of: " ", with: ""))
            }
            vendorForms = Array(forms)

            var n = Set<String>(), b = Set<String>()
            for p in plugins {
                let base = (p.name as NSString).deletingPathExtension
                if base.count >= 4 { n.insert(Self.norm(base)) }
                if p.bundleID.count >= 4 { b.insert(Self.norm(p.bundleID)) }
            }
            names = Array(n)
            ids = Array(b)
        }

        static func norm(_ s: String) -> String {
            s.precomposedStringWithCanonicalMapping.lowercased()
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        static func compact(_ s: String) -> String {
            norm(s).replacingOccurrences(of: " ", with: "")
        }

        func matchReason(_ value: String) -> String? {
            let e = Self.norm(value)
            guard !e.isEmpty else { return nil }
            for form in vendorForms where Self.containsWord(e, form) {
                return "имя производителя: \(form)"
            }
            for name in names where Self.containsWord(e, name) {
                return "имя плагина: \(name)"
            }
            for id in ids where Self.isBundleMatch(e, id) {
                return "bundle ID: \(id)"
            }
            return nil
        }

        func matches(_ value: String) -> Bool {
            return matchReason(value) != nil
        }

        static func containsWord(_ hay: String, _ needle: String) -> Bool {
            guard !needle.isEmpty else { return false }
            var start = hay.startIndex
            while let range = hay.range(of: needle, range: start..<hay.endIndex) {
                let before = range.lowerBound > hay.startIndex ? hay[hay.index(before: range.lowerBound)] : nil
                let after = range.upperBound < hay.endIndex ? hay[range.upperBound] : nil
                let beforeOK = before == nil || !(before!.isLetter || before!.isNumber)
                let afterOK = after == nil || !(after!.isLetter || after!.isNumber)
                if beforeOK && afterOK { return true }
                start = range.upperBound
            }
            return false
        }

        static func isBundleMatch(_ value: String, _ id: String) -> Bool {
            if value == id { return true }
            if value.hasPrefix(id + ".") { return true }
            if value.contains("." + id + ".") { return true }
            return false
        }
    }

    // MARK: вспомогательное

    static func expand(_ path: String) -> String { (path as NSString).expandingTildeInPath }

    static func entries(_ path: String) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
    }

    static func size(_ path: String) -> Int64 {
        guard FileManager.default.fileExists(atPath: path) else { return 0 }
        let url = URL(fileURLWithPath: path)
        if let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .totalFileAllocatedSizeKey]),
           v.isDirectory != true {
            return Int64(v.totalFileAllocatedSize ?? v.fileSize ?? 0)
        }
        guard let en = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey],
            options: [], errorHandler: { _, _ in true }) else { return 0 }
        var total: Int64 = 0
        var steps = 0
        for case let item as URL in en {
            steps += 1; if steps > 30_000 { break }
            let v = try? item.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            total += Int64(v?.totalFileAllocatedSize ?? v?.fileSize ?? 0)
        }
        return total
    }

    static func textFile(_ path: String) -> String? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let size = attrs[.size] as? Int, size > 0, size < 20_000_000,
              let data = FileManager.default.contents(atPath: path) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    static func expandHistoryGlobs() -> [String] {
        var out: [String] = []
        for pattern in historyGlobs {
            let full = expand(pattern)
            let dir = (full as NSString).deletingLastPathComponent
            let mask = (full as NSString).lastPathComponent
            for entry in entries(dir) {
                if mask.hasPrefix("*"), entry.hasSuffix(String(mask.dropFirst())) {
                    out.append(dir + "/" + entry)
                }
            }
        }
        return out
    }

    static func isActivationPlist(_ path: String) -> Bool {
        guard let out = shell("/usr/bin/plutil", ["-p", path]) else { return false }
        return out.contains("KeyCode") || out.contains("License")
            || out.contains("Serial") || out.contains("UserID")
    }

    static func dsStoreMentions(_ path: String, _ m: Matcher) -> Bool {
        guard let data = FileManager.default.contents(atPath: path) else { return false }
        for encoding in [String.Encoding.utf16BigEndian, .utf16LittleEndian] {
            if let text = String(data: data, encoding: encoding) {
                for line in text.components(separatedBy: "\u{0}") where m.matches(line) { return true }
            }
        }
        for needle in [m.vendor] + m.names {
            for form in Set([needle, needle.capitalized, needle.lowercased()]) {
                for encoding in [String.Encoding.utf16BigEndian, .utf16LittleEndian, .utf8] {
                    if let encoded = form.data(using: encoding), data.range(of: encoded) != nil {
                        return true
                    }
                }
            }
        }
        return false
    }

    static func mountedVolumes() -> [String] {
        (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: []) ?? [])
            .map(\.path).filter { $0 != "/" && !$0.hasPrefix("/System/Volumes") }
    }

    static func findFiles(_ root: String, extensions: [String], depth: Int) -> [String] {
        var args = [root, "-maxdepth", String(depth), "("]
        for (i, ext) in extensions.enumerated() {
            if i > 0 { args.append("-o") }
            args.append(contentsOf: ["-iname", "*.\(ext)"])
        }
        args.append(contentsOf: [")", "-print"])
        guard let out = shell("/usr/bin/find", args, timeout: 6) else { return [] }
        return out.split(separator: "\n").map(String.init)
    }

    static func pkgutilPackages() -> [String] {
        guard let out = shell("/usr/sbin/pkgutil", ["--pkgs"]) else { return [] }
        return out.split(separator: "\n").map(String.init)
    }

    static func keychainHas(_ account: String) -> Bool {
        shell("/usr/bin/security", ["find-generic-password", "-s", account]) != nil
    }

    static func launchServices() -> [(bundleID: String, path: String, identifier: String)] {
        guard let dump = shell(lsregister, ["-dump"], timeout: 20) else { return [] }
        var records: [(String, String, String)] = []
        var bundleID = "", path = "", identifier = ""
        func clean(_ v: String) -> String {
            v.replacingOccurrences(of: #"\s+\(0x[0-9a-fA-F]+\)$"#, with: "", options: .regularExpression)
        }
        func flush() {
            if !path.isEmpty || !identifier.isEmpty {
                records.append((clean(bundleID), clean(path), clean(identifier)))
            }
            bundleID = ""; path = ""; identifier = ""
        }
        for rawLine in dump.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            if line.hasPrefix("---") { flush(); continue }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            switch key {
            case "bundle id": bundleID = value
            case "path": path = value
            case "identifier": identifier = value
            default: break
            }
        }
        flush()
        return records
    }

    static func shellDetailed(_ exe: String, _ args: [String], timeout: TimeInterval = 8) -> (Int32, String)? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let handle = pipe.fileHandleForReading
        let lock = NSLock()
        var data = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            let d = handle.readDataToEndOfFile()
            lock.lock(); data = d; lock.unlock()
            group.leave()
        }
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.03) }
        let timedOut = p.isRunning
        if timedOut { kill(p.processIdentifier, SIGKILL) }
        p.waitUntilExit()
        _ = group.wait(timeout: .now() + 2)
        lock.lock(); let output = String(decoding: data, as: UTF8.self); lock.unlock()
        if timedOut { return (124, output) }
        return (p.terminationStatus, output)
    }

    static func shell(_ exe: String, _ args: [String], timeout: TimeInterval = 8) -> String? {
        guard let result = shellDetailed(exe, args, timeout: timeout), result.0 == 0 else { return nil }
        return result.1
    }

    static func adminDirectory() -> String {
        let dir = PluginCore.appSupportURL.appendingPathComponent("Admin", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        return dir.path
    }

    /// Пишет временный скрипт только в приватный каталог 0700 и удаляет его после запуска.
    static func runAdminScript(_ body: String, timeout: TimeInterval = 180) -> (Int32, String)? {
        let dir = adminDirectory()
        let path = dir + "/admin-\(UUID().uuidString).sh"
        do {
            try body.write(toFile: path, atomically: true, encoding: .utf8)
        } catch { return nil }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        let command = "/bin/bash " + shQuote(path)
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let result = shellDetailed("/usr/bin/osascript",
            ["-e", "do shell script \"\(escaped)\" with administrator privileges"], timeout: timeout)
        try? FileManager.default.removeItem(atPath: path)
        return result
    }
}

// MARK: - Удаление следов (в Корзину)

enum TraceRemover {

    struct Result {
        var trashed = 0
        var admin = 0
        var history = 0
        var ls = 0
        var failed: [String] = []
        var remaining = 0
    }

    static func adminScript(for adminItems: [TraceItem]) -> String {
        let trash = NSHomeDirectory() + "/.Trash"
        var body = "#!/bin/bash\nset -u\n"
        for item in adminItems {
            let uid = String(UUID().uuidString.prefix(8))
            if item.action == "admin" {
                let name = (item.path as NSString).lastPathComponent
                let dest = trash + "/\(uid)-\(name)"
                body += "if mv -n \(shQuote(item.path)) \(shQuote(dest)) 2>/dev/null; then printf 'OK|%s\\n' \(shQuote(item.path)); else printf 'FAIL|%s\\n' \(shQuote(item.path)); fi\n"
            } else if item.action == "forget" {
                if item.path.hasPrefix("pkgutil:") {
                    let pkg = String(item.path.dropFirst("pkgutil:".count))
                    body += "if /usr/sbin/pkgutil --forget \(shQuote(pkg)) >/dev/null 2>&1; then printf 'OK|%s\\n' \(shQuote(item.path)); else printf 'FAIL|%s\\n' \(shQuote(item.path)); fi\n"
                } else {
                    let pkg = ((item.path as NSString).lastPathComponent as NSString).deletingPathExtension
                    let name = (item.path as NSString).lastPathComponent
                    let dest = trash + "/\(uid)-\(name)"
                    body += "if mv -n \(shQuote(item.path)) \(shQuote(dest)) 2>/dev/null && /usr/sbin/pkgutil --forget \(shQuote(pkg)) >/dev/null 2>&1; then printf 'OK|%s\\n' \(shQuote(item.path)); else printf 'FAIL|%s\\n' \(shQuote(item.path)); fi\n"
                }
            }
        }
        body += "exit 0\n"
        return body
    }

    static func remove(_ items: [TraceItem], vendors: [String], plugins: [Plugin],
                       completion: @escaping (Result) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let vendor = vendors.first ?? ""
            var result = Result()
            let fm = FileManager.default
            let trash = URL(fileURLWithPath: NSHomeDirectory() + "/.Trash", isDirectory: true)
            try? fm.createDirectory(at: trash, withIntermediateDirectories: true)

            func uniqueTrashURL(_ name: String) -> URL {
                var url = trash.appendingPathComponent(name)
                if fm.fileExists(atPath: url.path) {
                    url = trash.appendingPathComponent("\(name)-\(UUID().uuidString.prefix(8))")
                }
                return url
            }

            for item in items {
                switch item.action {
                case "history":
                    guard let text = TraceFinder.textFile(item.path) else { result.failed.append(item.path); continue }
                    // резервная копия в Корзину
                    let backup = uniqueTrashURL((item.path as NSString).lastPathComponent + "-backup")
                    try? fm.copyItem(atPath: item.path, toPath: backup.path)
                    let kept = text.components(separatedBy: "\n").filter { line in
                        !TraceFinder.Matcher(vendor: vendor, plugins: plugins).matches(line)
                    }
                    if let data = kept.joined(separator: "\n").data(using: .utf8) {
                        try? data.write(to: URL(fileURLWithPath: item.path))
                        result.history += 1
                    } else {
                        result.failed.append(item.path)
                    }

                case "ls":
                    _ = TraceFinder.shell(TraceFinder.lsregister, ["-u", item.path], timeout: 8)
                    result.ls += 1

                case "report":
                    continue

                case "forget":
                    // квитанции удаляются пакетно ниже
                    continue

                case "admin":
                    continue // ниже, одним пакетом

                default:
                    do {
                        try fm.trashItem(at: URL(fileURLWithPath: item.path), resultingItemURL: nil)
                        result.trashed += 1
                    } catch {
                        result.failed.append(item.path)
                    }
                }
            }

            // Системные пути и receipts — одним запросом с правами администратора.
            let adminItems = items.filter { $0.action == "admin" || $0.action == "forget" }
            if !adminItems.isEmpty {
                let body = adminScript(for: adminItems)
                var okCount = 0
                var failed: [String] = []
                if let result = TraceFinder.runAdminScript(body, timeout: 180) {
                    let out = result.1
                    for line in out.split(separator: "\n") {
                        if line.hasPrefix("OK|") {
                            okCount += 1
                        } else if line.hasPrefix("FAIL|") {
                            failed.append(String(line.dropFirst("FAIL|".count)))
                        }
                    }
                    if out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        failed = adminItems.map(\.path)
                    }
                } else {
                    failed = adminItems.map(\.path)
                }
                for item in adminItems where item.action == "admin" {
                    if FileManager.default.fileExists(atPath: item.path) && !failed.contains(item.path) {
                        failed.append(item.path)
                    }
                }
                result.admin += okCount
                result.failed += failed
            }
            result.failed = Array(Set(result.failed))

            // Проверка: что осталось.
            result.remaining = vendors.reduce(0) {
                $0 + TraceFinder.find(vendor: $1, plugins: plugins)
                    .filter { $0.action != "ls" && $0.action != "report" }.count
            }
            DispatchQueue.main.async { completion(result) }
        }
    }
}

// MARK: - Предпросмотр

final class TraceSelectionController: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let items: [TraceItem]
    private(set) var checked: [Bool]

    init(items: [TraceItem]) {
        self.items = items
        self.checked = Array(repeating: true, count: items.count)
    }

    var selectedItems: [TraceItem] {
        zip(items, checked).filter { $0.1 }.map { $0.0 }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = NSTableCellView()
        let item = items[row]
        if tableColumn?.identifier.rawValue == "check" {
            let box = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggle(_:)))
            box.tag = row
            box.state = checked[row] ? .on : .off
            box.frame = NSRect(x: 4, y: 2, width: 18, height: 18)
            cell.addSubview(box)
        } else {
            let reason = item.note.map { " · \($0)" } ?? ""
            let text = "\(item.kind)  ·  \(item.shortPath)  ·  \(item.sizeText)\(reason)"
            let label = makeLabel(text, size: 11)
            label.frame = NSRect(x: 2, y: 3, width: 660, height: 17)
            cell.addSubview(label)
        }
        return cell
    }

    @objc private func toggle(_ sender: NSButton) {
        guard sender.tag >= 0 && sender.tag < checked.count else { return }
        checked[sender.tag] = sender.state == .on
    }
}

enum TracePreview {

    /// Показывает полный список с чекбоксами. Возвращает выбранные элементы или nil при отмене.
    static func select(vendor: String, items: [TraceItem]) -> [TraceItem]? {
        let alert = NSAlert()
        alert.messageText = "Удалить следы «\(vendor)»?"
        let total = items.reduce(Int64(0)) { $0 + $1.bytes }
        let systemCount = items.filter(\.isSystem).count
        alert.informativeText = "Найдено объектов: \(items.count) · \(human(total)).\n"
            + "Снимите галочки с того, что удалять не нужно. Причина совпадения — после размера."
            + (systemCount > 0 ? "\nДля \(systemCount) системных объектов потребуется пароль администратора." : "")

        let controller = TraceSelectionController(items: items)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 720, height: 340))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let tv = NSTableView(frame: scroll.bounds)
        tv.rowHeight = 22
        tv.usesAlternatingRowBackgroundColors = true
        let checkCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("check"))
        checkCol.width = 26
        let nameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        nameCol.width = 690
        tv.addTableColumn(checkCol)
        tv.addTableColumn(nameCol)
        tv.dataSource = controller
        tv.delegate = controller
        scroll.documentView = tv
        alert.accessoryView = scroll
        alert.addButton(withTitle: "Удалить выбранное")
        alert.addButton(withTitle: "Отмена")
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return controller.selectedItems
    }

    static func human(_ bytes: Int64) -> String {
        if bytes >= 1_073_741_824 { return String(format: "%.1f ГБ", Double(bytes) / 1_073_741_824) }
        if bytes >= 1_048_576 { return String(format: "%.1f МБ", Double(bytes) / 1_048_576) }
        return "\(bytes / 1024) КБ"
    }
}

private extension TraceItem {
    var shortPath: String { path.replacingOccurrences(of: NSHomeDirectory(), with: "~") }
}
