import Cocoa

// MARK: - Модель данных

struct Plugin: Identifiable, Hashable {
    let id: String
    let name: String
    let path: String
    let format: String
    let vendor: String
    let category: String
    let sizeKB: Int
    let version: String
    let bundleID: String
    let arch: String
    let modified: String
    let link: String
    let enabled: Bool
    let stored: String
    let broken: Bool

    var sizeText: String {
        if sizeKB >= 1_048_576 { return String(format: "%.1f ГБ", Double(sizeKB) / 1_048_576.0) }
        if sizeKB >= 1024 { return "\(sizeKB / 1024) МБ" }
        return "\(sizeKB) КБ"
    }
    var isLinked: Bool { link != "-" }
    var baseName: String { (name as NSString).deletingPathExtension.lowercased() }
    var shortPath: String { path.replacingOccurrences(of: NSHomeDirectory(), with: "~") }
}


func shellRun(_ launch: String, _ args: [String]) -> (Int32, String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: launch)
    p.arguments = args
    let out = Pipe()
    p.standardOutput = out
    p.standardError = Pipe()
    do { try p.run() } catch { return (-1, "") }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
}

func scanPlugins(full: Bool = false) -> [Plugin] {
    return PluginCore.scanPlugins(full: full)
}

// MARK: - Цвета

enum Palette {
    static let accent = AmpTheme.red
    static func vendor(_ v: String) -> NSColor {
        let list: [NSColor] = [
            NSColor(srgbRed: 0.36, green: 0.62, blue: 0.98, alpha: 1),
            NSColor(srgbRed: 0.98, green: 0.55, blue: 0.32, alpha: 1),
            NSColor(srgbRed: 0.40, green: 0.80, blue: 0.55, alpha: 1),
            NSColor(srgbRed: 0.85, green: 0.40, blue: 0.70, alpha: 1),
            NSColor(srgbRed: 0.95, green: 0.72, blue: 0.25, alpha: 1),
            NSColor(srgbRed: 0.45, green: 0.75, blue: 0.90, alpha: 1)
        ]
        var h = 5381
        for u in v.unicodeScalars { h = ((h << 5) &+ h) &+ Int(u.value) }
        return list[abs(h) % list.count]
    }
}

// MARK: - Состояние

final class AppModel {
    var plugins: [Plugin] = []
    var search = ""
    var category: String?
    var format: String?
    var vendor: String?
    var selection = Set<String>()
    var libraryFilter: String? = nil
    var changedIDs: Set<String> = []
    private var scanGeneration = 0
    var onChange: (() -> Void)?

    var filtered: [Plugin] {
        plugins.filter { p in
            if let c = category, p.category != c { return false }
            if let f = format, p.format != f { return false }
            if let v = vendor, p.vendor != v { return false }
            if libraryFilter == "disabled" && p.enabled { return false }
            if libraryFilter == "broken" && !p.broken { return false }
            if libraryFilter == "notmoved" && (p.isLinked || p.broken) { return false }
            if libraryFilter == "changes" && !changedIDs.contains(p.id) { return false }
            if libraryFilter == "duplicates" && !duplicateNames.contains(p.baseName) { return false }
            if !search.isEmpty {
                let q = search.lowercased()
                if !(p.name.lowercased().contains(q) || p.vendor.lowercased().contains(q) || p.path.lowercased().contains(q)) { return false }
            }
            return true
        }
    }

    var categories: [(String, Int)] { count(\.category, ["Effect", "Instrument", "MIDI", "Utility"]) }
    var formats: [(String, Int)] { count(\.format, ["AU", "VST3", "VST", "AAX"]) }
    var vendors: [(String, Int)] {
        Dictionary(grouping: plugins, by: \.vendor).map { ($0.key, $0.value.count) }
            .sorted { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }
    }

    private func count(_ kp: KeyPath<Plugin, String>, _ order: [String]) -> [(String, Int)] {
        let g = Dictionary(grouping: plugins, by: { $0[keyPath: kp] })
        return order.compactMap { k in g[k].map { (k, $0.count) } }
    }

    var selected: [Plugin] { plugins.filter { selection.contains($0.id) } }

    private var dupCache: Set<String> = []

    private func rebuildDupCache() {
        var counts: [String: Int] = [:]
        for p in plugins { counts[p.baseName, default: 0] += 1 }
        dupCache = Set(counts.filter { $0.value > 1 }.keys)
    }

    var duplicateNames: Set<String> { dupCache }
    var duplicatesCount: Int { plugins.filter { duplicateNames.contains($0.baseName) }.count }
    var disabledCount: Int { plugins.filter { !$0.enabled }.count }
    var brokenCount: Int { plugins.filter { $0.broken }.count }
    var notMovedCount: Int { plugins.filter { !$0.isLinked && !$0.broken }.count }
    var changesCount: Int { changedIDs.count }

    func toggle(_ p: Plugin) {
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = PluginCore.toggle(p)
            DispatchQueue.main.async {
                guard ok else { self.onChange?(); return }
                if let i = self.plugins.firstIndex(where: { $0.id == p.id }) {
                    let old = self.plugins[i]
                    let kind = old.format == "AU" ? "Components" : old.format
                    let disabledPath = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                        .appendingPathComponent("PluginVault/Disabled/\(kind)/\(old.name)").path
                    self.plugins[i] = Plugin(id: old.id, name: old.name, path: old.path, format: old.format,
                                             vendor: old.vendor, category: old.category, sizeKB: old.sizeKB,
                                             version: old.version, bundleID: old.bundleID, arch: old.arch,
                                             modified: old.modified, link: old.link, enabled: !old.enabled,
                                             stored: old.enabled ? disabledPath : old.path, broken: old.broken)
                }
                self.onChange?()
            }
        }
    }

    func totalText(_ list: [Plugin]) -> String {
        let kb = list.reduce(0) { $0 + $1.sizeKB }
        if kb >= 1_048_576 { return String(format: "%.1f ГБ", Double(kb) / 1_048_576.0) }
        return "\(kb / 1024) МБ"
    }

    private var historyURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PluginVault", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("history.json")
    }

    private func snapshot(of list: [Plugin]) -> [String: String] {
        var d: [String: String] = [:]
        for p in list { d[p.name + "|" + p.format + "|" + p.path] = p.version }
        return d
    }

    private func loadHistory() -> [String: String] {
        guard let data = try? Data(contentsOf: historyURL),
              let d = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return d
    }

    private func saveHistory(_ d: [String: String]) {
        if let data = try? JSONEncoder().encode(d) { try? data.write(to: historyURL) }
    }

    private func computeChanges(_ list: [Plugin]) -> Set<String> {
        let old = loadHistory()
        var changed = Set<String>()
        if old.isEmpty { return changed }
        for p in list {
            let key = p.name + "|" + p.format + "|" + p.path
            if let v = old[key] {
                if v != p.version { changed.insert(p.id) }
            } else {
                changed.insert(p.id)
            }
        }
        return changed
    }

    private func csvField(_ s: String) -> String {
        if s.contains(";") || s.contains("\"") || s.contains("\n") || s.contains("\r") {
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return s
    }

    func exportCSV() -> String {
        var rows = ["Плагин;Формат;Производитель;Категория;Версия;Размер;Путь;Включён;Битая ссылка;Изменён"]
        for p in filtered {
            rows.append([p.name, p.format, p.vendor, p.category, p.version, p.sizeText,
                         p.path, p.enabled ? "да" : "нет", p.broken ? "да" : "нет", p.modified]
                        .map { csvField($0) }
                        .joined(separator: ";"))
        }
        return "\u{FEFF}" + rows.joined(separator: "\r\n")
    }

    func scan(full: Bool = false, completion: @escaping () -> Void) {
        scanGeneration += 1
        let gen = scanGeneration
        DispatchQueue.global(qos: .userInitiated).async {
            let found = scanPlugins(full: full)
            DispatchQueue.main.async {
                guard gen == self.scanGeneration else { return }
                self.changedIDs = self.computeChanges(found)
                self.plugins = found
                self.rebuildDupCache()
                self.saveHistory(self.snapshot(of: found))
                self.selection = self.selection.filter { id in found.contains { $0.id == id } }
                completion()
                self.onChange?()
            }
        }
    }

    func repairAU(completion: @escaping () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            _ = PluginCore.repairAU()
            DispatchQueue.main.async { completion() }
        }
    }

    func deleteSelected(completion: @escaping (String, [String]) -> Void) {
        let items = selected
        guard !items.isEmpty else { completion("Ничего не выбрано", []); return }
        DispatchQueue.global(qos: .userInitiated).async {
            let res = PluginCore.delete(items)
            DispatchQueue.main.async {
                self.selection.removeAll()
                var msg = "Удалено: \(res.ok)"
                if res.trashed > 0 { msg += " (в Корзину: \(res.trashed))" }
                if res.folder > 0 { msg += " (в папку удалённых: \(res.folder))" }
                if !res.failed.isEmpty { msg += " · не удалось: \(res.failed.count)" }
                let gone = Set(items.map(\.id))
                self.plugins.removeAll { gone.contains($0.id) && !res.failed.contains($0.path) }
                completion(msg, res.failed)
                self.onChange?()
            }
        }
    }

    func moveToVault(target: String, completion: @escaping (String) -> Void) {
        let items = plugins
        DispatchQueue.global(qos: .userInitiated).async {
            let res = PluginCore.moveToVault(items, target: target)
            DispatchQueue.main.async {
                if res.moved > 0 {
                    completion("Перенесено на диск: \(res.moved)")
                } else if res.failed.isEmpty {
                    completion("Переносить нечего — все плагины уже на диске")
                } else {
                    completion("Не удалось перенести: \(res.failed.count) (нужны права администратора?)")
                }
                self.repairAU { self.scan { } }
            }
        }
    }
}

func shQuote(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

extension String {
    var shellQuoted: String {
        "\"" + replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}

// MARK: - Логотипы производителей

final class LogoStore {
    static let shared = LogoStore()
    private var cache: [String: NSImage] = [:]
    private let fm = FileManager.default

    var folder: URL {
        let dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PluginVault/Logos", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func logo(for vendor: String) -> NSImage? {
        if let cached = cache[vendor] { return cached }
        let base = folder.appendingPathComponent(vendor)
        for ext in ["png", "jpg", "jpeg", "tiff", "icns"] {
            let url = base.appendingPathExtension(ext)
            if let img = NSImage(contentsOf: url) {
                cache[vendor] = img
                return img
            }
        }
        return nil
    }

    func invalidate() { cache.removeAll() }
}


// MARK: - Иконки плагинов

final class PluginIconStore {
    static let shared = PluginIconStore()
    private var cache: [String: NSImage?] = [:]
    private var apps: [(String, String)]?

    func icon(for plugin: Plugin) -> NSImage? {
        let key = plugin.link != "-" ? plugin.link : plugin.path
        if let cached = cache[key] { return cached }
        var result: NSImage?
        for path in [plugin.link, plugin.path] where path != "-" && !path.isEmpty {
            if let img = bundleIcon(path) { result = img; break }
        }
        if result == nil { result = appIcon(for: plugin) }
        cache[key] = result
        return result
    }

    func invalidate() { cache.removeAll(); apps = nil }

    private func bundleIcon(_ path: String) -> NSImage? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        if path.hasSuffix(".app") { return NSWorkspace.shared.icon(forFile: path) }
        let res = path + "/Contents/Resources"
        let info = path + "/Contents/Info.plist"
        if let dict = NSDictionary(contentsOfFile: info) as? [String: Any],
           let name = dict["CFBundleIconFile"] as? String, !name.isEmpty {
            for cand in [name, name + ".icns", (name as NSString).deletingPathExtension + ".icns"] {
                if let img = NSImage(contentsOfFile: res + "/" + cand) { return img }
            }
        }
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: res) else { return nil }
        let preferred = ["appicon.icns", "icon.icns"]
        for name in preferred where files.contains(where: { $0.lowercased() == name }) {
            if let img = NSImage(contentsOfFile: res + "/" + name) { return img }
        }
        for f in files.sorted() where f.lowercased().hasSuffix(".icns") {
            if let img = NSImage(contentsOfFile: res + "/" + f) { return img }
        }
        for dir in files {
            var isDir: ObjCBool = false
            let sub = res + "/" + dir
            guard fm.fileExists(atPath: sub, isDirectory: &isDir), isDir.boolValue,
                  let subFiles = try? fm.contentsOfDirectory(atPath: sub) else { continue }
            for f in subFiles.sorted() where f.lowercased().hasSuffix(".icns") {
                if let img = NSImage(contentsOfFile: sub + "/" + f) { return img }
            }
        }
        return nil
    }

    private func appIcon(for plugin: Plugin) -> NSImage? {
        let base = (plugin.name as NSString).deletingPathExtension
        guard base.count >= 4 else { return nil }
        if apps == nil { apps = Self.scanApps() }
        let nb = Self.norm(base)
        var best: (Int, String)?
        for (name, path) in apps ?? [] {
            let na = Self.norm(name)
            if na == nb { best = (1000, path); break }
            if na.contains(nb) || nb.contains(na) {
                let score = min(na.count, nb.count)
                if score >= 4, best == nil || score > best!.0 { best = (score, path) }
            }
        }
        guard let path = best?.1 else { return nil }
        return NSWorkspace.shared.icon(forFile: path)
    }

    private static func scanApps() -> [(String, String)] {
        var out: [(String, String)] = []
        let fm = FileManager.default
        for root in ["/Applications", NSHomeDirectory() + "/Applications"] {
            guard let en = fm.enumerator(atPath: root) else { continue }
            for case let rel as String in en {
                if rel.hasSuffix(".app") {
                    let name = ((rel as NSString).lastPathComponent as NSString).deletingPathExtension
                    out.append((name, root + "/" + rel))
                    en.skipDescendants()
                }
            }
        }
        return out
    }

    private static func norm(_ s: String) -> String {
        s.precomposedStringWithCanonicalMapping.lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
    }
}

// MARK: - Мелкие вью

func makeLabel(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = AmpTheme.cream) -> NSTextField {
    let l = NSTextField(labelWithString: text)
    l.font = AmpTheme.bodyFont(size, weight: weight)
    l.textColor = color
    l.lineBreakMode = .byTruncatingTail
    return l
}

func badge(_ text: String, color: NSColor) -> NSTextField {
    let l = NSTextField(labelWithString: " " + text + " ")
    l.font = .systemFont(ofSize: 10, weight: .semibold)
    l.textColor = color
    l.wantsLayer = true
    l.layer?.backgroundColor = color.withAlphaComponent(0.16).cgColor
    l.layer?.cornerRadius = 4
    l.sizeToFit()
    return l
}

final class AmpHeaderView: NSView {
    let fastKnob: AmpKnob
    let fullKnob: AmpKnob
    let lamp = AmpLampView()
    let statusLabel = NSTextField(labelWithString: "")
    private let titleLabel = NSTextField(labelWithString: "PLUGIN VAULT")
    private let subtitleLabel = NSTextField(labelWithString: "МЕНЕДЖЕР АУДИОПЛАГИНОВ")

    init(onFast: @escaping () -> Void, onFull: @escaping () -> Void) {
        self.fastKnob = AmpKnob(caption: "БЫСТРЫЙ", tooltip: "Быстрое сканирование через Spotlight", action: onFast)
        self.fullKnob = AmpKnob(caption: "ПОЛНЫЙ", tooltip: "Полное сканирование всех дисков и папок", action: onFull)
        super.init(frame: .zero)
        titleLabel.font = AmpTheme.titleFont(32)
        titleLabel.textColor = AmpTheme.ink
        titleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.font = AmpTheme.bodyFont(10, weight: .bold)
        subtitleLabel.textColor = AmpTheme.ink.withAlphaComponent(0.72)
        statusLabel.font = AmpTheme.bodyFont(10, weight: .bold)
        statusLabel.textColor = AmpTheme.ink
        statusLabel.alignment = .right
        addSubview(titleLabel)
        addSubview(subtitleLabel)
        addSubview(statusLabel)
        addSubview(lamp)
        addSubview(fastKnob)
        addSubview(fullKnob)
        setScanning(false, text: "ГОТОВ")
    }
    required init?(coder: NSCoder) { fatalError() }

    func setScanning(_ scanning: Bool, text: String) {
        lamp.isOn = scanning
        statusLabel.stringValue = text
        fastKnob.isSpinning = scanning
        fullKnob.isSpinning = scanning
        setAccessibilityLabel("Статус: \(text)")
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        titleLabel.frame = NSRect(x: 24, y: h - 48, width: min(460, bounds.width - 430), height: 40)
        subtitleLabel.frame = NSRect(x: 26, y: 14, width: min(440, bounds.width - 430), height: 16)
        let statusW: CGFloat = 150
        let statusX = bounds.width - statusW - 20
        statusLabel.frame = NSRect(x: statusX, y: h / 2 - 8, width: statusW, height: 16)
        lamp.frame = NSRect(x: statusX - 26, y: h / 2 - 9, width: 18, height: 18)
        let knobW: CGFloat = 104
        let knobH: CGFloat = h - 6
        fullKnob.frame = NSRect(x: lamp.frame.minX - 12 - knobW, y: 2, width: knobW, height: knobH)
        fastKnob.frame = NSRect(x: fullKnob.frame.minX - knobW, y: 2, width: knobW, height: knobH)
    }

    override func draw(_ dirtyRect: NSRect) {
        AmpTheme.brass.setFill()
        bounds.fill()
        for y in stride(from: 10, to: bounds.height - 2, by: 3) {
            NSColor.black.withAlphaComponent(0.045).setFill()
            NSRect(x: 0, y: y, width: bounds.width, height: 1).fill()
        }
        NSColor.black.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 6).fill()
        AmpTheme.cream.setFill()
        NSRect(x: 0, y: 7, width: bounds.width, height: 2).fill()
    }
}

final class GlyphView: NSView {
    init(plugin: Plugin, size: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        wantsLayer = true
        let c = Palette.vendor(plugin.vendor)
        layer?.cornerRadius = size * 0.26
        layer?.borderWidth = 1
        layer?.borderColor = c.withAlphaComponent(0.45).cgColor
        if let grad = CAGradientLayer() as CAGradientLayer? {
            grad.colors = [c.withAlphaComponent(0.35).cgColor, c.withAlphaComponent(0.10).cgColor]
            grad.startPoint = CGPoint(x: 0, y: 1)
            grad.endPoint = CGPoint(x: 1, y: 0)
            grad.cornerRadius = size * 0.26
            grad.frame = NSRect(x: 0, y: 0, width: size, height: size)
            layer?.insertSublayer(grad, at: 0)
        }

        if let img = PluginIconStore.shared.icon(for: plugin) {
            let iv = NSImageView(image: img)
            iv.imageScaling = .scaleProportionallyUpOrDown
            let inset = size * 0.12
            iv.frame = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
            addSubview(iv)
            return
        }
        if let img = LogoStore.shared.logo(for: plugin.vendor) {
            let iv = NSImageView(image: img)
            iv.imageScaling = .scaleProportionallyUpOrDown
            iv.frame = NSRect(x: size * 0.16, y: size * 0.16, width: size * 0.68, height: size * 0.68)
            addSubview(iv)
            return
        }
        let initials = GlyphView.initials(of: plugin.vendor)
        let label = NSTextField(labelWithString: initials)
        label.font = .systemFont(ofSize: size * (initials.count > 1 ? 0.34 : 0.42), weight: .bold)
        label.textColor = c
        label.alignment = .center
        label.frame = NSRect(x: 0, y: size * 0.5 - size * 0.22, width: size, height: size * 0.44)
        addSubview(label)
    }
    required init?(coder: NSCoder) { fatalError() }

    static func initials(of vendor: String) -> String {
        let words = vendor.split(separator: " ").prefix(2)
        let letters = words.compactMap { $0.first }.map(String.init).joined()
        if letters.isEmpty { return "?" }
        return letters.uppercased().prefix(2).description
    }
}

// MARK: - Сайдбар

final class SidebarRow: NSView {
    let key: String
    var isActive = false { didSet { needsDisplay = true } }
    private let titleLabel: NSTextField
    private let countLabel: NSTextField
    private let iconView: NSImageView
    private let tintColor: NSColor
    private let onClick: () -> Void

    init(icon: String, title: String, count: Int, tint: NSColor, key: String, onClick: @escaping () -> Void) {
        self.key = key
        self.onClick = onClick
        self.tintColor = tint
        self.titleLabel = makeLabel(title, size: 13, weight: .medium, color: AmpTheme.cream)
        self.countLabel = makeLabel("\(count)", size: 11, weight: .medium, color: AmpTheme.creamDim)
        self.iconView = NSImageView()
        super.init(frame: .zero)
        iconView.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        iconView.contentTintColor = tint
        iconView.frame = NSRect(x: 8, y: 4, width: 16, height: 16)
        addSubview(iconView)
        titleLabel.frame = NSRect(x: 30, y: 3, width: 150, height: 18)
        addSubview(titleLabel)
        countLabel.alignment = .right
        countLabel.frame = NSRect(x: 170, y: 4, width: 34, height: 16)
        addSubview(countLabel)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("\(title), \(count)")
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool { needsDisplay = true; return super.becomeFirstResponder() }
    override func resignFirstResponder() -> Bool { needsDisplay = true; return super.resignFirstResponder() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 || event.keyCode == 36 || event.keyCode == 76 {
            onClick()
        } else {
            super.keyDown(with: event)
        }
    }

    override func layout() {
        super.layout()
        iconView.frame = NSRect(x: 8, y: (bounds.height - 16) / 2, width: 16, height: 16)
        titleLabel.frame = NSRect(x: 30, y: (bounds.height - 18) / 2, width: bounds.width - 74, height: 18)
        countLabel.frame = NSRect(x: bounds.width - 44, y: (bounds.height - 16) / 2, width: 34, height: 16)
    }

    override func draw(_ dirtyRect: NSRect) {
        if isActive {
            AmpTheme.red.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 3, yRadius: 3).fill()
            NSColor.black.setStroke()
            let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 3, yRadius: 3)
            border.lineWidth = 1.5
            border.stroke()
            titleLabel.textColor = AmpTheme.cream
            countLabel.textColor = AmpTheme.cream.withAlphaComponent(0.85)
            iconView.contentTintColor = AmpTheme.cream
        } else {
            titleLabel.textColor = AmpTheme.cream
            countLabel.textColor = AmpTheme.creamDim
            iconView.contentTintColor = tintColor
        }
        if window?.firstResponder === self {
            AmpTheme.cream.setStroke()
            let focus = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 3, yRadius: 3)
            focus.lineWidth = 2
            focus.stroke()
        }
        super.draw(dirtyRect)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        onClick()
    }
}

final class SidebarView: NSView {
    private let model: AppModel
    private let stack = NSStackView()
    private var rows: [SidebarRow] = []
    private let onSelect: () -> Void
    private let onPurge: () -> Void

    init(model: AppModel, onSelect: @escaping () -> Void, onPurge: @escaping () -> Void) {
        self.model = model
        self.onSelect = onSelect
        self.onPurge = onPurge
        super.init(frame: .zero)

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        addSubview(scroll)

        let purge = AmpButton(title: "Удалить все следы…", style: .danger) { [weak self] in self?.onPurge() }
        purge.translatesAutoresizingMaskIntoConstraints = false
        addSubview(purge)
        let separator = NSView()
        separator.wantsLayer = true
        separator.layer?.backgroundColor = AmpTheme.cream.withAlphaComponent(0.28).cgColor
        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(separator)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            scroll.bottomAnchor.constraint(equalTo: separator.topAnchor, constant: -8),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            separator.bottomAnchor.constraint(equalTo: purge.topAnchor, constant: -8),
            separator.heightAnchor.constraint(equalToConstant: 1),
            purge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            purge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            purge.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            purge.heightAnchor.constraint(equalToConstant: 46)
        ])
        setAccessibilityLabel("Разделы и производители")

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = stack
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentView.topAnchor)
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    func rebuild() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        rows.removeAll()

        addHeader("БИБЛИОТЕКА")
        addRow(icon: "square.stack.3d.up", title: "Все плагины", count: model.plugins.count, tint: .white)
        addRow(icon: "doc.on.doc", title: "Дубликаты", count: model.duplicatesCount, tint: .systemOrange)
        addRow(icon: "eye.slash", title: "Выключенные", count: model.disabledCount, tint: .systemGray)
        addRow(icon: "exclamationmark.triangle", title: "Битые ссылки", count: model.brokenCount, tint: .systemRed)
        addRow(icon: "internaldrive", title: "Ещё на Mac", count: model.notMovedCount, tint: .systemTeal)
        addRow(icon: "clock.arrow.circlepath", title: "Изменения", count: model.changesCount, tint: .systemYellow)

        addHeader("КАТЕГОРИИ")
        for (name, count) in model.categories {
            addRow(icon: iconForCategory(name), title: name, count: count, tint: Palette.accent)
        }
        addHeader("ФОРМАТЫ")
        for (name, count) in model.formats {
            addRow(icon: "square.stack.3d.up", title: name, count: count, tint: AmpTheme.brass)
        }
        addHeader("ПРОИЗВОДИТЕЛИ")
        for (name, count) in model.vendors {
            addRow(icon: "building.2", title: name, count: count, tint: Palette.vendor(name))
        }

        refreshSelection()
    }

    private func iconForCategory(_ c: String) -> String {
        switch c {
        case "Effect": return "waveform"
        case "Instrument": return "pianokeys"
        case "MIDI": return "pianokeys"
        default: return "wrench.and.screwdriver"
        }
    }

    private func addHeader(_ text: String) {
        let l = makeLabel(text, size: 11, weight: .bold, color: AmpTheme.brass)
        let box = NSView()
        box.addSubview(l)
        l.frame = NSRect(x: 8, y: 4, width: 200, height: 16)
        box.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(box)
        box.heightAnchor.constraint(equalToConstant: 28).isActive = true
        box.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    private func addRow(icon: String, title: String, count: Int, tint: NSColor) {
        let row = SidebarRow(icon: icon, title: title, count: count, tint: tint, key: title) { [weak self] in
            guard let self else { return }
            self.model.category = nil; self.model.format = nil; self.model.vendor = nil; self.model.libraryFilter = nil
            if title == "Все плагины" {
                // ничего не фильтруем
            } else if title == "Дубликаты" {
                self.model.libraryFilter = "duplicates"
            } else if title == "Выключенные" {
                self.model.libraryFilter = "disabled"
            } else if title == "Битые ссылки" {
                self.model.libraryFilter = "broken"
            } else if title == "Ещё на Mac" {
                self.model.libraryFilter = "notmoved"
            } else if title == "Изменения" {
                self.model.libraryFilter = "changes"
            } else if self.model.categories.contains(where: { $0.0 == title }) {
                self.model.category = title
            } else if self.model.formats.contains(where: { $0.0 == title }) {
                self.model.format = title
            } else if self.model.vendors.contains(where: { $0.0 == title }) {
                self.model.vendor = title
            }
            self.refreshSelection()
            self.onSelect()
        }
        row.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(row)
        row.heightAnchor.constraint(equalToConstant: 44).isActive = true
        row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        rows.append(row)
    }

    private func refreshSelection() {
        for r in rows {
            var active = (model.category == r.key || model.format == r.key || model.vendor == r.key)
            if r.key == "Все плагины" && model.category == nil && model.format == nil && model.vendor == nil && model.libraryFilter == nil { active = true }
            if r.key == "Дубликаты" && model.libraryFilter == "duplicates" { active = true }
            if r.key == "Выключенные" && model.libraryFilter == "disabled" { active = true }
            if r.key == "Битые ссылки" && model.libraryFilter == "broken" { active = true }
            if r.key == "Ещё на Mac" && model.libraryFilter == "notmoved" { active = true }
            if r.key == "Изменения" && model.libraryFilter == "changes" { active = true }
            r.isActive = active
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        AmpTheme.tolexPattern.setFill()
        bounds.fill()
        AmpTheme.cream.withAlphaComponent(0.18).setFill()
        NSRect(x: bounds.maxX - 2, y: 0, width: 2, height: bounds.height).fill()
    }
}

// MARK: - Строка таблицы

final class PluginRowView: NSTableCellView {
    private let glyph: NSView
    private let toggle: AmpToggleButton
    private let nameLabel = makeLabel("", size: 14, weight: .bold, color: AmpTheme.ink)
    private let vendorLabel = makeLabel("", size: 11, color: AmpTheme.ink.withAlphaComponent(0.70))
    private let formatBadge = makeLabel("", size: 10, weight: .bold, color: AmpTheme.red)
    private let sizeLabel = makeLabel("", size: 11, color: AmpTheme.ink.withAlphaComponent(0.75))
    private let stateLabel = makeLabel("", size: 10, weight: .medium, color: AmpTheme.ink.withAlphaComponent(0.55))

    init(plugin: Plugin, onToggle: @escaping () -> Void) {
        self.glyph = GlyphView(plugin: plugin, size: 38)
        self.toggle = AmpToggleButton(isOn: plugin.enabled,
                                      label: plugin.enabled ? "Выключить \(plugin.name)" : "Включить \(plugin.name)") {
            onToggle()
        }
        super.init(frame: .zero)
        addSubview(toggle)
        addSubview(glyph)
        addSubview(nameLabel)
        addSubview(vendorLabel)
        addSubview(formatBadge)
        addSubview(sizeLabel)
        addSubview(stateLabel)

        nameLabel.stringValue = plugin.name
        nameLabel.textColor = plugin.enabled ? AmpTheme.ink : AmpTheme.ink.withAlphaComponent(0.5)
        vendorLabel.stringValue = plugin.vendor + "  ·  " + plugin.modified
        formatBadge.stringValue = plugin.format
        sizeLabel.stringValue = plugin.sizeText
        sizeLabel.alignment = .right
        if plugin.broken {
            stateLabel.stringValue = "битая ссылка"
            stateLabel.textColor = AmpTheme.red
            nameLabel.textColor = AmpTheme.red
        } else if !plugin.enabled {
            stateLabel.stringValue = "выключен"
            stateLabel.textColor = NSColor(srgbRed: 0.55, green: 0.36, blue: 0.05, alpha: 1)
        } else if plugin.isLinked {
            stateLabel.stringValue = "на диске"
            stateLabel.textColor = NSColor(srgbRed: 0.18, green: 0.42, blue: 0.22, alpha: 1)
        } else {
            stateLabel.stringValue = "в системе"
            stateLabel.textColor = AmpTheme.ink.withAlphaComponent(0.55)
        }
        stateLabel.alignment = .right
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        toggle.frame = NSRect(x: 4, y: (bounds.height - 44) / 2, width: 44, height: 44)
        glyph.frame = NSRect(x: 50, y: (bounds.height - 38) / 2, width: 38, height: 38)
        nameLabel.frame = NSRect(x: 98, y: bounds.height / 2 + 2, width: bounds.width - 270, height: 18)
        vendorLabel.frame = NSRect(x: 98, y: bounds.height / 2 - 19, width: bounds.width - 290, height: 15)
        formatBadge.frame = NSRect(x: bounds.width - 168, y: bounds.height / 2 + 2, width: 60, height: 16)
        sizeLabel.frame = NSRect(x: bounds.width - 168, y: bounds.height / 2 - 19, width: 60, height: 15)
        stateLabel.frame = NSRect(x: bounds.width - 104, y: bounds.height / 2 - 8, width: 92, height: 14)
    }
}

final class AmpTableRowView: NSTableRowView {
    override var isOpaque: Bool { true }

    override func drawBackground(in dirtyRect: NSRect) {
        AmpTheme.cream.setFill()
        bounds.fill()
        AmpTheme.ink.withAlphaComponent(0.12).setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }

    override func drawSelection(in dirtyRect: NSRect) {
        AmpTheme.brass.setFill()
        bounds.fill()
        NSColor.black.withAlphaComponent(0.45).setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }
}

// MARK: - Главный контроллер

final class ThreePaneSplit: NSSplitView {
    private var didInit = false
    override func layout() {
        super.layout()
        if !didInit && bounds.width > 500 && subviews.count == 3 {
            didInit = true
            setPosition(260, ofDividerAt: 0)
            setPosition(bounds.width - 340, ofDividerAt: 1)
        }
    }
}

final class MainWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSSplitViewDelegate {
    private let model = AppModel()
    private let table = NSTableView()
    private var sidebar: SidebarView!
    private var detailContainer: NSView!
    private var splitView: NSSplitView?
    private var headerView: AmpHeaderView?
    private var statusLabel: NSTextField!
    private var countLabel: NSTextField!
    private var searchField: NSTextField!
    private var updateButton: NSButton?
    private var updateBanner: NSView?
    private var updateBannerLabel: NSTextField?
    private var updateBannerHeight: NSLayoutConstraint?
    private var updateNowButton: NSButton?
    private var pendingUpdate: AppRelease?
    private var updateInstallInProgress = false
    private var initialUpdateChecked = false

    convenience init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 780),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Plugin Vault"
        window.center()
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = AmpTheme.tolex
        window.minSize = NSSize(width: 1000, height: 660)
        self.init(window: window)
        buildUI()
        model.onChange = { [weak self] in self?.reload() }
        startScanUI("Сканирую…")
        model.repairAU { [weak self] in
            guard let self else { return }
            self.model.scan { [weak self] in self?.stopScanUI() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, let split = self.splitView else { return }
            split.setPosition(260, ofDividerAt: 0)
            split.setPosition(split.bounds.width - 340, ofDividerAt: 1)
        }
    }

    private func buildUI() {
        guard let window, let content = window.contentView else { return }

        let header = AmpHeaderView(onFast: { [weak self] in self?.doScan() },
                                   onFull: { [weak self] in self?.doFullScan() })
        header.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(header)
        self.headerView = header

        sidebar = SidebarView(model: model,
                              onSelect: { [weak self] in self?.reload() },
                              onPurge: { [weak self] in self?.doPurgeTraces() })
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        sidebar.widthAnchor.constraint(equalToConstant: 260).isActive = true

        let listPane = TolexView()

        // верхняя панель: поиск и прямоугольные кнопки
        searchField = NSTextField()
        searchField.isEditable = true
        searchField.isSelectable = true
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.wantsLayer = true
        searchField.layer?.backgroundColor = AmpTheme.cream.cgColor
        searchField.layer?.borderWidth = 2
        searchField.layer?.borderColor = NSColor.black.cgColor
        searchField.layer?.cornerRadius = 0
        searchField.textColor = AmpTheme.ink
        searchField.font = AmpTheme.bodyFont(13)
        searchField.focusRingType = .none
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        searchField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        searchField.heightAnchor.constraint(equalToConstant: 44).isActive = true
        searchField.widthAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
        if let cell = searchField.cell as? NSTextFieldCell {
            cell.usesSingleLineMode = true
            cell.placeholderAttributedString = NSAttributedString(
                string: "Поиск плагина, бренда или пути",
                attributes: [.font: AmpTheme.bodyFont(13), .foregroundColor: AmpTheme.ink.withAlphaComponent(0.58)])
        }
        searchField.setAccessibilityLabel("Поиск плагина, бренда или пути")

        let moveBtn = makeAmpButton("На диск", .cream) { [weak self] in self?.doMove() }
        let exportBtn = makeAmpButton("Экспорт CSV", .cream) { [weak self] in self?.doExport() }
        let selBtn = makeAmpButton("Выбрать все", .cream) { [weak self] in self?.selectAllRows() }
        let updateBtn = makeAmpButton("Обновления", .brass) { [weak self] in self?.manualCheckUpdates() }
        self.updateButton = updateBtn
        let delBtn = makeAmpButton("Удалить", .danger) { [weak self] in self?.doDelete() }

        let row1 = NSStackView(views: [searchField, moveBtn, exportBtn])
        row1.orientation = .horizontal
        row1.spacing = 8
        row1.alignment = .centerY
        row1.translatesAutoresizingMaskIntoConstraints = false
        let row2 = NSStackView(views: [selBtn, updateBtn, delBtn])
        row2.orientation = .horizontal
        row2.spacing = 8
        row2.alignment = .centerY
        row2.translatesAutoresizingMaskIntoConstraints = false

        let bar = NSStackView(views: [row1, row2])
        bar.orientation = .vertical
        bar.alignment = .leading
        bar.spacing = 6
        bar.translatesAutoresizingMaskIntoConstraints = false
        listPane.addSubview(bar)

        NSLayoutConstraint.activate([
            row1.widthAnchor.constraint(equalTo: bar.widthAnchor),
            row2.widthAnchor.constraint(equalTo: bar.widthAnchor),
            bar.leadingAnchor.constraint(equalTo: listPane.leadingAnchor, constant: 12),
            bar.trailingAnchor.constraint(equalTo: listPane.trailingAnchor, constant: -12),
            bar.topAnchor.constraint(equalTo: listPane.topAnchor, constant: 12),
            bar.heightAnchor.constraint(equalToConstant: 94)
        ])

        // баннер доступного обновления (скрыт, пока обновлений нет)
        let banner = NSView()
        banner.wantsLayer = true
        banner.layer?.backgroundColor = AmpTheme.brass.withAlphaComponent(0.96).cgColor
        banner.layer?.borderWidth = 2
        banner.layer?.borderColor = NSColor.black.cgColor
        banner.layer?.cornerRadius = 0
        banner.translatesAutoresizingMaskIntoConstraints = false
        banner.isHidden = true
        listPane.addSubview(banner)
        self.updateBanner = banner

        let ubLabel = makeLabel("", size: 12, weight: .bold, color: AmpTheme.ink)
        ubLabel.translatesAutoresizingMaskIntoConstraints = false
        ubLabel.lineBreakMode = .byTruncatingTail
        banner.addSubview(ubLabel)
        self.updateBannerLabel = ubLabel

        let ubGo = AmpButton(title: "Обновить", style: .cream) { [weak self] in self?.installPendingUpdate() }
        ubGo.translatesAutoresizingMaskIntoConstraints = false
        banner.addSubview(ubGo)
        self.updateNowButton = ubGo

        let ubHide = AmpButton(title: "×", style: .dark) { [weak self] in
            self?.updateBanner?.isHidden = true
            self?.updateBannerHeight?.constant = 0
        }
        ubHide.translatesAutoresizingMaskIntoConstraints = false
        banner.addSubview(ubHide)

        let bannerHeight = banner.heightAnchor.constraint(equalToConstant: 0)
        self.updateBannerHeight = bannerHeight
        NSLayoutConstraint.activate([
            banner.topAnchor.constraint(equalTo: bar.bottomAnchor),
            banner.leadingAnchor.constraint(equalTo: listPane.leadingAnchor, constant: 12),
            banner.trailingAnchor.constraint(equalTo: listPane.trailingAnchor, constant: -12),
            bannerHeight,
            ubLabel.leadingAnchor.constraint(equalTo: banner.leadingAnchor, constant: 10),
            ubLabel.centerYAnchor.constraint(equalTo: banner.centerYAnchor),
            ubLabel.trailingAnchor.constraint(lessThanOrEqualTo: ubGo.leadingAnchor, constant: -8),
            ubGo.trailingAnchor.constraint(equalTo: ubHide.leadingAnchor, constant: -4),
            ubGo.centerYAnchor.constraint(equalTo: banner.centerYAnchor),
            ubHide.trailingAnchor.constraint(equalTo: banner.trailingAnchor, constant: -6),
            ubHide.centerYAnchor.constraint(equalTo: banner.centerYAnchor)
        ])

        // таблица
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = true
        scroll.backgroundColor = AmpTheme.cream
        listPane.addSubview(scroll)

        table.dataSource = self
        table.delegate = self
        table.headerView = nil
        table.rowHeight = 64
        table.allowsMultipleSelection = true
        table.backgroundColor = AmpTheme.cream
        table.selectionHighlightStyle = .regular
        table.intercellSpacing = NSSize(width: 0, height: 0)
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
        col.resizingMask = .autoresizingMask
        table.addTableColumn(col)
        scroll.documentView = table

        let footer = NSView()
        footer.translatesAutoresizingMaskIntoConstraints = false
        listPane.addSubview(footer)
        countLabel = makeLabel("", size: 11, weight: .medium, color: AmpTheme.creamDim)
        statusLabel = makeLabel("", size: 11, color: AmpTheme.creamDim)
        statusLabel.alignment = .right
        for l in [countLabel!, statusLabel!] {
            l.translatesAutoresizingMaskIntoConstraints = false
            footer.addSubview(l)
        }
        let logosBtn = AmpButton(title: "Логотипы", style: .dark) {
            NSWorkspace.shared.open(LogoStore.shared.folder)
        }
        logosBtn.toolTip = "Открыть папку логотипов производителей"
        logosBtn.translatesAutoresizingMaskIntoConstraints = false
        footer.addSubview(logosBtn)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: banner.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: listPane.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: listPane.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor),

            footer.leadingAnchor.constraint(equalTo: listPane.leadingAnchor, constant: 14),
            footer.trailingAnchor.constraint(equalTo: listPane.trailingAnchor, constant: -14),
            footer.bottomAnchor.constraint(equalTo: listPane.bottomAnchor),
            footer.heightAnchor.constraint(equalToConstant: 48),
            countLabel.leadingAnchor.constraint(equalTo: footer.leadingAnchor),
            countLabel.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            statusLabel.trailingAnchor.constraint(equalTo: footer.trailingAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            logosBtn.trailingAnchor.constraint(equalTo: statusLabel.leadingAnchor, constant: -10),
            logosBtn.centerYAnchor.constraint(equalTo: footer.centerYAnchor)
        ])

        // детальная панель
        let detail = TolexView()
        detailContainer = detail

        let split = ThreePaneSplit()
        split.isVertical = true
        split.dividerStyle = .thin
        split.delegate = self
        split.translatesAutoresizingMaskIntoConstraints = false
        sidebar.frame = NSRect(x: 0, y: 0, width: 260, height: 780)
        listPane.frame = NSRect(x: 0, y: 0, width: 700, height: 780)
        detail.frame = NSRect(x: 0, y: 0, width: 340, height: 780)
        let panes: [NSView] = [sidebar, listPane, detail]
        for v in panes {
            v.autoresizingMask = [.width, .height]
            split.addSubview(v)
        }
        split.setHoldingPriority(.defaultHigh, forSubviewAt: 0)
        split.setHoldingPriority(.defaultLow, forSubviewAt: 1)
        split.setHoldingPriority(.defaultHigh, forSubviewAt: 2)
        content.addSubview(split)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: content.topAnchor),
            header.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 96),
            split.topAnchor.constraint(equalTo: header.bottomAnchor),
            split.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            split.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            split.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])

        self.splitView = split

        showDetail(nil)
    }

    private func makeAmpButton(_ title: String, _ style: AmpButton.Style, action: @escaping () -> Void) -> AmpButton {
        let b = AmpButton(title: title, style: style, action: action)
        b.translatesAutoresizingMaskIntoConstraints = false
        b.heightAnchor.constraint(equalToConstant: 44).isActive = true
        return b
    }

    private func makeIconButton(_ symbol: String, tooltip: String, action: @escaping () -> Void) -> NSButton {
        let img: NSImage = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
            ?? NSImage(systemSymbolName: "questionmark.circle", accessibilityDescription: tooltip)
            ?? NSImage()
        let b = NSButton(image: img, target: ButtonProxy.shared, action: #selector(ButtonProxy.fire))
        b.bezelStyle = .texturedRounded
        b.toolTip = tooltip
        b.translatesAutoresizingMaskIntoConstraints = false
        b.setContentHuggingPriority(.required, for: .horizontal)
        b.widthAnchor.constraint(equalToConstant: 34).isActive = true
        b.heightAnchor.constraint(equalToConstant: 26).isActive = true
        ButtonProxy.shared.actions[b] = action
        return b
    }

    private func makeButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> NSButton {
        let b = NSButton(title: " " + title, image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage(), target: nil, action: nil)
        b.bezelStyle = .rounded
        b.imagePosition = .imageLeading
        b.font = .systemFont(ofSize: 12)
        b.target = ButtonProxy.shared
        b.action = #selector(ButtonProxy.fire)
        ButtonProxy.shared.actions[b] = action
        b.heightAnchor.constraint(equalToConstant: 26).isActive = true
        return b
    }

    // MARK: действия

    private func startScanUI(_ text: String) {
        statusLabel.stringValue = text
        headerView?.setScanning(true, text: "СКАНИРУЮ…")
    }

    private func stopScanUI() {
        statusLabel.stringValue = "Готов: \(model.plugins.count) плагинов"
        headerView?.setScanning(false, text: "ГОТОВ")
        if !initialUpdateChecked {
            initialUpdateChecked = true
            checkUpdates(silent: true)
        }
    }

    private func manualCheckUpdates() {
        if let release = pendingUpdate, !release.version.isEmpty {
            promptUpdate(release)
            return
        }
        checkUpdates(silent: false)
    }

    private func checkUpdates(silent: Bool) {
        if !silent { statusLabel.stringValue = "Проверяю обновления…" }
        GitHubUpdater.shared.check { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let release?):
                self.showUpdate(release, alert: silent)
            case .success(nil):
                self.pendingUpdate = nil
                self.updateBanner?.isHidden = true
                self.updateBannerHeight?.constant = 0
                self.updateButton?.contentTintColor = nil
                if !silent {
                    self.statusLabel.stringValue = "Установлена последняя версия \(GitHubUpdater.shared.currentVersion)"
                }
            case .failure(let error):
                if !silent {
                    self.statusLabel.stringValue = "Не удалось проверить обновления"
                    let a = NSAlert()
                    a.messageText = "Не удалось проверить обновления"
                    a.informativeText = error.localizedDescription
                    a.addButton(withTitle: "OK")
                    a.runModal()
                }
            }
        }
    }

    private func showUpdate(_ release: AppRelease, alert: Bool) {
        pendingUpdate = release
        updateBannerLabel?.stringValue = "Доступно обновление \(release.version) (у вас \(GitHubUpdater.shared.currentVersion))"
        updateBanner?.isHidden = false
        updateBannerHeight?.constant = 48
        updateButton?.toolTip = "Доступно обновление \(release.version)"
        updateButton?.contentTintColor = .systemGreen
        if alert { promptUpdate(release) }
    }

    private func promptUpdate(_ release: AppRelease) {
        let a = NSAlert()
        a.messageText = "Доступно обновление \(release.version)"
        var info = "У вас версия \(GitHubUpdater.shared.currentVersion).\n"
        if !release.notes.isEmpty { info += "\n" + release.notes }
        a.informativeText = info
        a.addButton(withTitle: "Обновить")
        a.addButton(withTitle: "Позже")
        if a.runModal() == .alertFirstButtonReturn {
            installPendingUpdate()
        }
    }

    private func installPendingUpdate() {
        if updateInstallInProgress { return }
        guard let release = pendingUpdate else {
            checkUpdates(silent: false)
            return
        }
        updateInstallInProgress = true
        updateNowButton?.isEnabled = false
        statusLabel.stringValue = "Скачиваю обновление…"
        GitHubUpdater.shared.install(release) { [weak self] text in
            self?.statusLabel.stringValue = text
        } completion: { [weak self] error in
            self?.updateInstallInProgress = false
            self?.updateNowButton?.isEnabled = true
            if let error = error {
                self?.statusLabel.stringValue = "Ошибка обновления"
                let a = NSAlert()
                a.messageText = "Не удалось установить обновление"
                a.informativeText = error.localizedDescription
                a.addButton(withTitle: "OK")
                a.runModal()
            }
        }
    }

    private func doScan() {
        startScanUI("Сканирую…")
        model.scan { [weak self] in self?.stopScanUI() }
    }

    private func doExport() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "plugin-vault.csv"
        panel.allowedContentTypes = []
        if panel.runModal() == .OK, let url = panel.url {
            try? model.exportCSV().write(to: url, atomically: true, encoding: .utf8)
            statusLabel.stringValue = "Список сохранён: \(url.lastPathComponent)"
        }
    }

    private func doFullScan() {
        startScanUI("Полное сканирование…")
        model.scan(full: true) { [weak self] in self?.stopScanUI() }
    }

    private func selectAllRows() {
        guard !model.filtered.isEmpty else { return }
        table.selectRowIndexes(IndexSet(0..<model.filtered.count), byExtendingSelection: false)
        tableViewSelectionDidChange(Notification(name: NSTableView.selectionDidChangeNotification, object: table))
        statusLabel.stringValue = "Выбрано: \(model.selection.count) — можно удалить"
    }

    private func doMove() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Перенести сюда"
        panel.message = "Выберите папку на диске, куда переносить плагины"
        if panel.runModal() == .OK, let url = panel.url {
            statusLabel.stringValue = "Копирую на диск…"
            model.moveToVault(target: url.path) { [weak self] msg in
                self?.statusLabel.stringValue = msg
                self?.reload()
            }
        }
    }

    private func doDelete() {
        guard !model.selection.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = "Удалить выбранные плагины?"
        alert.informativeText = "Будет удалено: \(model.selection.count). Файлы переместятся в Корзину, ссылки в системных папках исчезнут."
        alert.addButton(withTitle: "Удалить в Корзину")
        alert.addButton(withTitle: "Отмена")
        if alert.runModal() == .alertFirstButtonReturn {
            model.deleteSelected { [weak self] msg, failed in
                guard let self else { return }
                self.statusLabel.stringValue = msg
                self.reload()
                if !failed.isEmpty {
                    let a2 = NSAlert()
                    a2.messageText = "Часть плагинов не удалилась"
                    a2.informativeText = "Этим файлам нужны права администратора (\(failed.count) шт).\nУдалить их навсегда без Корзины?"
                    a2.addButton(withTitle: "Удалить навсегда")
                    a2.addButton(withTitle: "Оставить")
                    if a2.runModal() == .alertFirstButtonReturn {
                        let cmd = failed.map { "/bin/rm -rf " + $0.shellQuoted + "; " }.joined()
                        let esc = cmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
                        _ = shellRun("/usr/bin/osascript", ["-e", "do shell script \"\(esc)\" with administrator privileges"])
                        self.statusLabel.stringValue = "Удалено с правами администратора: \(failed.count)"
                        self.model.scan { [weak self] in self?.reload() }
                    }
                }
            }
        }
    }

    private func doPurgeTraces() {
        let chosen: Set<String>
        if let v = model.vendor {
            chosen = [v]
        } else if !model.selection.isEmpty {
            chosen = Set(model.selected.map(\.vendor))
        } else {
            let a = NSAlert()
            a.messageText = "Кого удалять?"
            a.informativeText = "Выберите производителя в списке слева или отметьте его плагины в таблице."
            a.addButton(withTitle: "Понятно")
            a.runModal()
            return
        }

        let vendors = Array(chosen).sorted()
        let targets = model.plugins.filter { chosen.contains($0.vendor) }
        guard !targets.isEmpty else { return }
        let title = vendors.count == 1 ? vendors[0] : "\(vendors.count) производителей"

        var includeHistory = false
        let historyAlert = NSAlert()
        historyAlert.messageText = "Дополнительно"
        historyAlert.informativeText = "Очистить историю команд shell? Перед изменением файл истории сохраняется в Корзину."
        let historyCheckbox = NSButton(checkboxWithTitle: "Очистить историю shell (zsh/bash)", target: nil, action: nil)
        historyCheckbox.state = .off
        historyAlert.accessoryView = historyCheckbox
        historyAlert.addButton(withTitle: "Продолжить")
        historyAlert.addButton(withTitle: "Отмена")
        if historyAlert.runModal() != .alertFirstButtonReturn { return }
        includeHistory = historyCheckbox.state == .on

        statusLabel.stringValue = "Ищу следы «\(title)»…"
        DispatchQueue.global(qos: .userInitiated).async {
            var items: [TraceItem] = []
            for v in vendors {
                items += TraceFinder.find(vendor: v, plugins: targets.filter { $0.vendor == v }, includeHistory: includeHistory)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.statusLabel.stringValue = ""
                guard !items.isEmpty else {
                    let a = NSAlert()
                    a.messageText = "Следов не найдено"
                    a.informativeText = "«\(title)»: ни файлов, ни записей не осталось."
                    a.addButton(withTitle: "OK")
                    a.runModal()
                    return
                }
                guard let selected = TracePreview.select(vendor: title, items: items), !selected.isEmpty else { return }
                let systemCount = selected.filter { $0.action == "admin" || $0.action == "forget" }.count
                if systemCount > 0 {
                    let warn = NSAlert()
                    warn.messageText = "Потребуется пароль администратора"
                    warn.informativeText = "Системных объектов: \(systemCount). Сейчас появится запрос пароля — без него эти файлы останутся."
                    warn.addButton(withTitle: "Продолжить")
                    warn.addButton(withTitle: "Отмена")
                    guard warn.runModal() == .alertFirstButtonReturn else { return }
                }
                NSApp.activate(ignoringOtherApps: true)
                self.statusLabel.stringValue = "Удаляю следы «\(title)»…"
                TraceRemover.remove(selected, vendors: vendors, plugins: targets) { result in
                    self.model.scan { self.reload() }
                    let a = NSAlert()
                    a.messageText = "Следы «\(title)» удалены"
                    var text = "В Корзину: \(result.trashed) · системных: \(result.admin) · "
                        + "история: \(result.history) · регистраций: \(result.ls)"
                    if !result.failed.isEmpty {
                        text += "\nНе удалось: \(result.failed.count) — нужен пароль или файл занят."
                    }
                    text += "\nОсталось следов после проверки: \(result.remaining)"
                    a.informativeText = text
                    a.addButton(withTitle: "OK")
                    a.runModal()
                    if !result.failed.isEmpty {
                        let retry = NSAlert()
                        retry.messageText = "Часть следов осталась"
                        retry.informativeText = "Не удалось переместить: \(result.failed.count).\nУдалить их навсегда, без Корзины?"
                        retry.addButton(withTitle: "Удалить навсегда")
                        retry.addButton(withTitle: "Оставить")
                        if retry.runModal() == .alertFirstButtonReturn {
                            let cmd = result.failed.map { "/bin/rm -rf " + $0.shellQuoted + "; " }.joined()
                            let esc = cmd.replacingOccurrences(of: "\\", with: "\\\\")
                                .replacingOccurrences(of: "\"", with: "\\\"")
                            _ = shellRun("/usr/bin/osascript", ["-e", "do shell script \"\(esc)\" with administrator privileges"])
                            self.model.scan { self.reload() }
                        }
                    }
                    self.statusLabel.stringValue = ""
                }
            }
        }
    }

    func dumpState() {
        print("DUMP rows=\(table.numberOfRows)")
        print("DUMP filtered=\(model.filtered.count) plugins=\(model.plugins.count)")
        print("DUMP duplicates=\(model.duplicatesCount) disabled=\(model.disabledCount) broken=\(model.brokenCount) notMoved=\(model.notMovedCount) changes=\(model.changesCount)")
        print("DUMP tableFrame=\(table.frame) scroll=\(table.enclosingScrollView?.frame ?? .zero)")
        print("DUMP count=\(countLabel.stringValue) status=\(statusLabel.stringValue)")
        if let sp = splitView {
            print("DUMP split=\(sp.bounds)")
            for (i, v) in sp.subviews.enumerated() { print("DUMP pane\(i)=\(v.frame)") }
            sp.setPosition(300, ofDividerAt: 0)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                for (idx, v) in sp.subviews.enumerated() { print("DUMP later", idx, v.frame) }
            }
        }
        if let sf = searchField, let sp = sf.superview {
            print("DUMP bar=\(sp.frame)")
            for v in sp.subviews {
                let hasImg = (v as? NSButton)?.image != nil
                print("DUMP item=\(v.frame) \(String(describing: type(of: v))) image=\(hasImg)")
            }
        }
        if let d = detailContainer { print("DUMP detail=\(d.frame)") }
        if table.numberOfRows > 0 {
            table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            tableViewSelectionDidChange(Notification(name: NSTableView.selectionDidChangeNotification, object: table))
            print("DUMP selected=\(table.selectedRow) detailSubviews=\(detailContainer.subviews.count)")
        }
        if let s = sidebar { s.rebuild() }
        print("DUMP sidebarRebuildOk")
    }

    func splitView(_ splitView: NSSplitView, constrainSplitPosition proposedPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        let w = splitView.bounds.width
        if dividerIndex == 0 { return min(max(proposedPosition, 180), 340) }
        if dividerIndex == 1 { return min(max(proposedPosition, 620), w - 260) }
        return proposedPosition
    }

    func splitView(_ splitView: NSSplitView, canCollapseSubview subview: NSView) -> Bool { false }

    // MARK: обновление

    func reload() {
        sidebar.rebuild()
        table.reloadData()
        countLabel.stringValue = "\(model.filtered.count) плагинов · \(model.totalText(model.filtered))"
        if statusLabel.stringValue.isEmpty { statusLabel.stringValue = "Готов" }
        let sel = table.selectedRow
        if sel >= 0 && sel < model.filtered.count { showDetail(model.filtered[sel]) } else { showDetail(nil) }
    }

    private func showDetail(_ plugin: Plugin?) {
        detailContainer.subviews.forEach { $0.removeFromSuperview() }
        guard let p = plugin else {
            let l = makeLabel("Выберите плагин", size: 13, weight: .medium, color: AmpTheme.creamDim)
            l.translatesAutoresizingMaskIntoConstraints = false
            detailContainer.addSubview(l)
            NSLayoutConstraint.activate([l.centerXAnchor.constraint(equalTo: detailContainer.centerXAnchor),
                                         l.centerYAnchor.constraint(equalTo: detailContainer.centerYAnchor)])
            return
        }

        let glyph = GlyphView(plugin: p, size: 56)
        glyph.translatesAutoresizingMaskIntoConstraints = false
        let name = makeLabel(p.name, size: 15, weight: .bold)
        let vendor = makeLabel(p.vendor, size: 11, color: AmpTheme.creamDim)
        let fm = makeLabel(p.format + "  ·  " + p.category, size: 10, weight: .semibold, color: Palette.accent)

        let head = NSStackView(views: [glyph, { let v = NSStackView(views: [name, vendor, fm]); v.orientation = .vertical; v.alignment = .leading; v.spacing = 1; return v }()])
        head.orientation = .horizontal
        head.spacing = 12
        head.alignment = .centerY

        let rows = [
            ("Версия", p.version), ("Bundle ID", p.bundleID), ("Размер", p.sizeText),
            ("Изменён", p.modified), ("Архитектура", p.arch), ("Ссылка", p.isLinked ? "есть" : "нет"),
            ("Статус", p.enabled ? "включён" : "выключен")
        ]
        var infoViews: [NSView] = []
        for (k, v) in rows {
            let key = makeLabel(k, size: 11, color: AmpTheme.creamDim)
            key.setContentHuggingPriority(.defaultHigh, for: .horizontal)
            let val = makeLabel(v, size: 11, weight: .medium)
            let line = NSStackView(views: [key, val])
            line.orientation = .horizontal
            line.spacing = 8
            line.alignment = .firstBaseline
            infoViews.append(line)
        }

        let pathTitle = makeLabel("ПУТЬ", size: 10, weight: .bold, color: AmpTheme.brass)
        let path = makeLabel(p.shortPath, size: 11, color: AmpTheme.creamDim)
        path.lineBreakMode = .byTruncatingMiddle
        path.font = .monospacedSystemFont(ofSize: 10, weight: .regular)

        let reveal = AmpButton(title: "Показать в Finder", style: .cream) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p.path)])
        }

        let stack = NSStackView(views: [head, NSBox.separator(), NSStackView(views: infoViews), NSBox.separator(), pathTitle, path, reveal])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        detailContainer.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: detailContainer.topAnchor, constant: 18),
            stack.leadingAnchor.constraint(equalTo: detailContainer.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: detailContainer.trailingAnchor, constant: -16)
        ])
    }

    // MARK: NSTableView

    func numberOfRows(in tableView: NSTableView) -> Int { model.filtered.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        return AmpTableRowView()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let p = model.filtered[row]
        return PluginRowView(plugin: p) { [weak self] in self?.model.toggle(p) }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        model.selection = Set(table.selectedRowIndexes.map { model.filtered[$0].id })
        let r = table.selectedRow
        showDetail(r >= 0 && r < model.filtered.count ? model.filtered[r] : nil)
    }

    func controlTextDidChange(_ obj: Notification) {
        model.search = searchField.stringValue
        table.reloadData()
        countLabel.stringValue = "\(model.filtered.count) плагинов · \(model.totalText(model.filtered))"
    }
}

// MARK: - Кнопки

final class ButtonProxy: NSObject {
    static let shared = ButtonProxy()
    var actions: [NSButton: () -> Void] = [:]
    @objc func fire(_ sender: NSButton) { actions[sender]?() }
}

extension NSBox {
    static func separator() -> NSBox {
        let b = NSBox()
        b.boxType = .separator
        return b
    }
}

// MARK: - Запуск

final class AppDelegate: NSObject, NSApplicationDelegate {
    var controller: MainWindowController?
    func applicationDidFinishLaunching(_ notification: Notification) {
        AmpTheme.registerFonts()
#if DEBUG
        if let idx = CommandLine.arguments.firstIndex(of: "--verify-update"), idx + 2 < CommandLine.arguments.count {
            let zip = CommandLine.arguments[idx + 1]
            let sig = CommandLine.arguments[idx + 2]
            var valid = false
            if let data = try? Data(contentsOf: URL(fileURLWithPath: zip)),
               let text = try? String(contentsOfFile: sig, encoding: .utf8),
               let sigData = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                valid = GitHubUpdater.verifySignature(sigData, for: data)
            }
            print("VERIFY \(valid)")
            exit(valid ? 0 : 1)
        }
        if CommandLine.arguments.contains("--self-test") {
            var ok = true
            let probe = Plugin(id: "1", name: "Ozone 12.component", path: "/tmp/x", format: "AU",
                               vendor: "iZotope", category: "Effect", sizeKB: 1, version: "1",
                               bundleID: "com.izotope.Ozone12", arch: "arm64", modified: "01.01.2026",
                               link: "-", enabled: true, stored: "/tmp/x", broken: false)
            let m = TraceFinder.Matcher(vendor: "iZotope", plugins: [probe])
            let good1 = m.matches("Ozone 12")
            let good2 = m.matches("com.izotope.Ozone12")
            let bad1 = m.matches("myozonefolder")
            let bad2 = m.matches("com.other.Ozone12x")
            print("MATCH good=\(good1 && good2) bad=\(!bad1 && !bad2)")
            if !(good1 && good2 && !bad1 && !bad2) { ok = false }
            let model = AppModel()
            model.plugins = [Plugin(id: "2", name: "Test;\"Plug\"\nLine", path: "/tmp/a;b",
                                    format: "VST3", vendor: "V", category: "Effect", sizeKB: 2,
                                    version: "1", bundleID: "b", arch: "arm64", modified: "01.01.2026",
                                    link: "-", enabled: true, stored: "/tmp/a;b", broken: false)]
            let csv = model.exportCSV()
            let bom = csv.hasPrefix("\u{FEFF}")
            let quoted = csv.contains("\"Test;\"\"Plug\"\"\nLine\"")
            print("CSV bom=\(bom) quoted=\(quoted)")
            if !(bom && quoted) { ok = false }
            let r1 = TraceItem(path: "/var/db/receipts/test.one.plist", kind: "Квитанция", bytes: 0,
                               isSystem: true, action: "forget", note: "пакет test.one")
            let r2 = TraceItem(path: "/var/db/receipts/test.two.plist", kind: "Квитанция", bytes: 0,
                               isSystem: true, action: "forget", note: "пакет test.two")
            let adminScript = TraceRemover.adminScript(for: [r1, r2])
            let receiptLines = adminScript.components(separatedBy: "\n").filter { $0.contains(".plist") }
            let uniqueReceipts = Set(receiptLines).count == receiptLines.count && receiptLines.count == 2
            let noInterpolationBug = !adminScript.contains("\\(")
            print("RECEIPTS unique=\(uniqueReceipts) literal=\(!noInterpolationBug)")
            if !(uniqueReceipts && noInterpolationBug) { ok = false }
            let adminDir = TraceFinder.adminDirectory()
            let perms = (try? FileManager.default.attributesOfItem(atPath: adminDir)[.posixPermissions] as? NSNumber)?.intValue ?? 0
            print("ADMIN perms=\(String(perms & 0o777, radix: 8))")
            if (perms & 0o777) != 0o700 { ok = false }

            print(ok ? "SELFTEST OK" : "SELFTEST FAILED")
            exit(ok ? 0 : 1)
        }
        if let idx = CommandLine.arguments.firstIndex(of: "--op-test"), idx + 2 < CommandLine.arguments.count {
            let op = CommandLine.arguments[idx + 1]
            let target = CommandLine.arguments[idx + 2]
            let list = PluginCore.scanPlugins(full: false)
            if op == "repair" {
                print("REPAIR \(PluginCore.repairAU())")
                exit(0)
            }
            guard let p = list.first(where: { $0.path == target || $0.name == target }) else {
                print("NOT FOUND"); exit(2)
            }
            switch op {
            case "toggle":
                print("TOGGLE \(PluginCore.toggle(p)) wasEnabled=\(p.enabled)")
            case "delete":
                let r = PluginCore.delete([p])
                print("DELETE ok=\(r.ok) trash=\(r.trashed) folder=\(r.folder) failed=\(r.failed.count)")
            case "move":
                let r = PluginCore.moveToVault([p], target: CommandLine.arguments[idx + 3])
                print("MOVE moved=\(r.moved) failed=\(r.failed.count)")
            default:
                print("UNKNOWN OP")
            }
            exit(0)
        }
        if CommandLine.arguments.contains("--scan-test") {
            let full = CommandLine.arguments.contains("--full")
            let ps = PluginCore.scanPlugins(full: full)
            print("COUNT \(ps.count)")
            for p in ps {
                print("\(p.name)\t\(p.format)\t\(p.vendor)\t\(p.sizeKB)\t\(p.arch)\t\(p.category)\t\(p.version)\t\(p.broken)\t\(p.enabled)\t\(p.link)")
            }
            exit(0)
        }
        if CommandLine.arguments.contains("--install-update") {
            GitHubUpdater.shared.check { result in
                switch result {
                case .success(let release?):
                    print("UPDATE \(release.version) — ставлю…")
                    fflush(stdout)
                    GitHubUpdater.shared.install(release, progress: { text in
                        print(text); fflush(stdout)
                    }, completion: { error in
                        if let error = error {
                            print("ERROR \(error.localizedDescription)")
                            exit(1)
                        }
                    })
                case .success(nil):
                    print("UP-TO-DATE \(GitHubUpdater.shared.currentVersion)")
                    exit(0)
                case .failure(let error):
                    print("ERROR \(error.localizedDescription)")
                    exit(1)
                }
            }
            return
        }

        if CommandLine.arguments.contains("--check-updates") {
            GitHubUpdater.shared.check { result in
                switch result {
                case .success(let release?):
                    print("UPDATE \(release.version) \(release.assetName)")
                case .success(nil):
                    print("UP-TO-DATE \(GitHubUpdater.shared.currentVersion)")
                case .failure(let error):
                    print("ERROR \(error.localizedDescription)")
                }
                exit(0)
            }
            return
        }
#endif
        NSApp.appearance = NSAppearance(named: .darkAqua)
        controller = MainWindowController()
        controller?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        if let status = GitHubUpdater.consumeStatus() {
            let alert = NSAlert()
            alert.messageText = "Обновление не удалось"
            alert.informativeText = status
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
#if DEBUG
        if CommandLine.arguments.contains("--dump") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
                self.dump()
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { NSApp.terminate(nil) }
            }
        }
#endif
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func dump() {
        guard let w = controller?.window else { print("DUMP: нет окна"); return }
        print("DUMP window=\(w.frame)")
        print("DUMP content=\(w.contentView?.frame ?? .zero)")
        print("DUMP subviews=\(w.contentView?.subviews.count ?? 0)")
        controller?.dumpState()
    }
}

// MARK: - Служебный режим: только показать следы (ничего не удаляет)

#if DEBUG
if let index = CommandLine.arguments.firstIndex(of: "--dump-traces"),
   index + 1 < CommandLine.arguments.count {
    let vendor = CommandLine.arguments[index + 1]
    let probe = Plugin(id: vendor, name: vendor, path: "", format: "", vendor: vendor,
                       category: "", sizeKB: 0, version: "", bundleID: "", arch: "",
                       modified: "", link: "-", enabled: true, stored: "", broken: false)
    let items = TraceFinder.find(vendor: vendor, plugins: [probe])
    for item in items {
        print("\(item.kind)\t\(item.sizeText)\t\(item.path)")
    }
    print("TOTAL \(items.count) \(TracePreview.human(items.reduce(0) { $0 + $1.bytes }))")
    exit(0)
}
#endif

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
