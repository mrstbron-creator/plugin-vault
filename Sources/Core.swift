import Foundation
import Cocoa
import Security
import Darwin

// MARK: - Результаты операций

struct CoreDeleteResult {
    var ok = 0
    var trashed = 0
    var folder = 0
    var failed: [String] = []
}

struct CoreMoveResult {
    var moved = 0
    var failed: [String] = []
}

// MARK: - Нативное ядро Plugin Vault

enum PluginCore {
    static let fm = FileManager.default
    static let home = NSHomeDirectory()

    static let appSupportURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PluginVault", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    static var disabledRoot: URL { appSupportURL.appendingPathComponent("Disabled", isDirectory: true) }
    static var manifestURL: URL { disabledRoot.appendingPathComponent("manifest.tsv") }
    static var deletedRoot: URL { appSupportURL.appendingPathComponent("Deleted", isDirectory: true) }

    static let standardDirs: [(String, String)] = [
        ("/Library/Audio/Plug-Ins/Components", "Components"),
        ("/Library/Audio/Plug-Ins/VST3", "VST3"),
        ("/Library/Audio/Plug-Ins/VST", "VST"),
        (home + "/Library/Audio/Plug-Ins/Components", "Components"),
        (home + "/Library/Audio/Plug-Ins/VST3", "VST3"),
        (home + "/Library/Audio/Plug-Ins/VST", "VST")
    ]

    // MARK: Форматы и пути

    static func isPluginExtension(_ ext: String) -> Bool {
        let e = ext.lowercased()
        return e == "component" || e == "vst3" || e == "vst" || e == "aaxplugin"
    }

    static func format(for ext: String) -> String {
        switch ext.lowercased() {
        case "component": return "AU"
        case "vst3": return "VST3"
        case "vst": return "VST"
        case "aaxplugin": return "AAX"
        default: return "?"
        }
    }

    static func kind(forFormat format: String) -> String {
        switch format {
        case "AU": return "Components"
        case "VST3": return "VST3"
        case "VST": return "VST"
        case "AAX": return "AAX"
        default: return "Other"
        }
    }

    static func baseName(_ name: String) -> String {
        (name as NSString).deletingPathExtension.lowercased()
    }

    static func isExcluded(_ path: String) -> Bool {
        if path.hasPrefix("/System/") || path.hasPrefix("/private/") { return true }
        if path.contains("/.Trash/") || path.contains("/.Trashes/") || path.contains("/Caches/") { return true }
        if path.contains("/Contents/PlugIns/") || path.contains(".bundle/Contents/") { return true }
        if path.contains("/node_modules/") { return true }
        if path.contains("/PluginVault/Disabled") || path.contains("/PluginVault/Deleted") { return true }
        if path.contains("/PLAGIN/_removed") { return true }
        return false
    }

    static func shouldPrune(_ path: String) -> Bool {
        if path == "/System" || path.hasPrefix("/System/") { return true }
        if path.hasPrefix("/private") || path.hasPrefix("/dev") { return true }
        if path.contains("/.Trash") || path.contains("/Caches") || path.contains("/node_modules") { return true }
        if path.contains("/Contents/PlugIns") || path.contains(".bundle/Contents") { return true }
        if path.contains("/PluginVault/Disabled") || path.contains("/PluginVault/Deleted") { return true }
        if path.contains("/PLAGIN/_removed") { return true }
        return false
    }

    // MARK: Обнаружение файлов

    static func mdfindPaths() -> [String] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        p.arguments = ["kMDItemFSName == '*.component'c || kMDItemFSName == '*.vst3'c || kMDItemFSName == '*.vst'c || kMDItemFSName == '*.aaxplugin'c"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    static func fullScanPaths() -> Set<String> {
        var result = Set<String>()
        let root = URL(fileURLWithPath: "/", isDirectory: true)
        guard let enumerator = fm.enumerator(at: root,
                                             includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                             options: [.skipsHiddenFiles],
                                             errorHandler: { _, _ in true }) else { return result }
        for case let url as URL in enumerator {
            let path = url.path
            if shouldPrune(path) {
                enumerator.skipDescendants()
                continue
            }
            if isPluginExtension((path as NSString).pathExtension) {
                result.insert(path)
                enumerator.skipDescendants()
            }
        }
        return result
    }

    // MARK: Метаданные

    static func infoDict(stored: String) -> [String: Any] {
        let p = stored + "/Contents/Info.plist"
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: p)),
              let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = obj as? [String: Any] else { return [:] }
        return dict
    }

    static func categoryFromInfo(_ info: [String: Any]) -> String? {
        guard let arr = info["AudioComponents"] as? [[String: Any]],
              let first = arr.first,
              let type = first["type"] as? String else { return nil }
        switch type {
        case "aufx", "aumf": return "Effect"
        case "aumu", "augn": return "Instrument"
        case "aumi": return "MIDI"
        default: return nil
        }
    }

    static func signingVendor(_ path: String) -> String? {
        var code: SecStaticCode?
        let url = URL(fileURLWithPath: path) as CFURL
        guard SecStaticCodeCreateWithPath(url, SecCSFlags(), &code) == errSecSuccess,
              let staticCode = code else { return nil }
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(staticCode, flags, &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return nil }
        guard let certs = dict[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let cert = certs.first else { return nil }
        var common: CFString?
        guard SecCertificateCopyCommonName(cert, &common) == errSecSuccess,
              let raw = common as String? else { return nil }
        var name = raw
        let prefix = "Developer ID Application: "
        if name.hasPrefix(prefix) { name.removeFirst(prefix.count) }
        if let range = name.range(of: " (", options: .backwards), name.hasSuffix(")") {
            name.removeSubrange(range.lowerBound..<name.endIndex)
        }
        return name.isEmpty ? nil : name
    }

    static func vendorOf(stored: String, name: String) -> String {
        let lower = name.lowercased()
        let rules: [(String, [String])] = [
            ("Waves", ["waveshell", "waves"]),
            ("Native Instruments", ["guitar rig", "kontakt", "reaktor", "massive", "battery", "absynth", "fm8", "super 8", "raum"]),
            ("Toontrack", ["ezbass", "ezdrummer", "ezkeys", "superior drummer"]),
            ("XLN Audio", ["addictive drums", "addictive keys"]),
            ("iZotope", ["ozone", "neutron", "nectar", "izotope", "iozone"]),
            ("Avid", ["pro tools", "avid"])
        ]
        for (vendor, keys) in rules {
            for key in keys where lower.contains(key) { return vendor }
        }
        if let signed = signingVendor(stored) { return signed }
        if stored.contains("/Waves/") { return "Waves" }
        if stored.contains("/Avid/") { return "Avid" }
        return "Другие"
    }

    static func archOf(_ path: String) -> String {
        guard let fh = FileHandle(forReadingAtPath: path) else { return "-" }
        defer { try? fh.close() }
        guard let data = try? fh.read(upToCount: 4096), data.count >= 8 else { return "-" }
        let b = [UInt8](data)
        func be(_ off: Int) -> UInt32 {
            return UInt32(b[off]) << 24 | UInt32(b[off + 1]) << 16 | UInt32(b[off + 2]) << 8 | UInt32(b[off + 3])
        }
        func le(_ off: Int) -> UInt32 {
            return UInt32(b[off]) | UInt32(b[off + 1]) << 8 | UInt32(b[off + 2]) << 16 | UInt32(b[off + 3]) << 24
        }
        let magicBE = be(0)
        var cpuTypes: [UInt32] = []
        if magicBE == 0xcafebabe {
            let n = Int(be(4))
            if n > 0 && n <= 32 {
                for i in 0..<n where 8 + i * 20 + 4 <= b.count { cpuTypes.append(be(8 + i * 20)) }
            }
        } else if magicBE == 0xcafebabf {
            let n = Int(be(4))
            if n > 0 && n <= 32 {
                for i in 0..<n where 8 + i * 32 + 4 <= b.count { cpuTypes.append(be(8 + i * 32)) }
            }
        } else {
            let magicLE = le(0)
            if magicLE == 0xfeedfacf || magicLE == 0xfeedface {
                cpuTypes.append(le(4))
            } else if magicBE == 0xfeedfacf || magicBE == 0xfeedface {
                cpuTypes.append(be(4))
            }
        }
        var names: [String] = []
        for type in cpuTypes {
            switch type {
            case 0x0100000c: names.append("arm64")
            case 0x0100000e: names.append("arm64e")
            case 0x01000007: names.append("x86_64")
            case 0x00000007: names.append("i386")
            case 0x0200000c: names.append("arm64_32")
            default: names.append(String(format: "cpu_%x", type))
            }
        }
        if names.isEmpty { return "-" }
        return Array(Set(names)).sorted().joined(separator: " ")
    }

    static func sizeKB(_ path: String) -> Int {
        if let attrs = try? fm.attributesOfItem(atPath: path), let type = attrs[.type] as? FileAttributeType {
            if type == .typeRegular { return Int((attrs[.size] as? Int64) ?? 0) / 1024 }
        }
        var total: Int64 = 0
        guard let enumerator = fm.enumerator(at: URL(fileURLWithPath: path),
                                             includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                                             options: [], errorHandler: { _, _ in true }) else { return 0 }
        for case let url as URL in enumerator {
            if let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
               vals.isRegularFile == true, let size = vals.fileSize {
                total += Int64(size)
            }
        }
        return Int(total / 1024)
    }

    static func makePlugin(path: String, stored: String, enabled: Bool, broken: Bool,
                           link: String?, categoryMap: [String: String]) -> Plugin? {
        let name = (path as NSString).lastPathComponent
        if name.isEmpty { return nil }
        let fmt = format(for: (path as NSString).pathExtension)
        let info = infoDict(stored: stored)
        let base = baseName(name)
        let category: String
        if fmt == "AU" {
            category = categoryFromInfo(info) ?? "Effect"
        } else {
            category = categoryMap[base] ?? "Effect"
        }
        let version = (info["CFBundleShortVersionString"] as? String)
            ?? (info["CFBundleVersion"] as? String) ?? "-"
        let bundleID = (info["CFBundleIdentifier"] as? String) ?? "-"
        var arch = "-"
        if let exe = info["CFBundleExecutable"] as? String {
            let exePath = stored + "/Contents/MacOS/" + exe
            if fm.fileExists(atPath: exePath) { arch = archOf(exePath) }
        }
        var modified = "-"
        if let attrs = try? fm.attributesOfItem(atPath: stored),
           let date = attrs[.modificationDate] as? Date {
            let df = DateFormatter()
            df.locale = Locale(identifier: "ru_RU")
            df.dateFormat = "dd.MM.yyyy"
            modified = df.string(from: date)
        }
        let size = sizeKB(stored)
        return Plugin(id: path, name: name, path: path, format: fmt,
                      vendor: vendorOf(stored: stored, name: name), category: category,
                      sizeKB: size, version: version, bundleID: bundleID, arch: arch,
                      modified: modified, link: link ?? "-", enabled: enabled,
                      stored: stored, broken: broken)
    }

    // MARK: Манифест выключенных

    static func readManifest() -> [(String, String)] {
        guard let text = try? String(contentsOf: manifestURL, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line in
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            return f.count >= 2 ? (f[0], f[1]) : nil
        }
    }

    static func writeManifest(_ entries: [(String, String)]) {
        try? fm.createDirectory(at: disabledRoot, withIntermediateDirectories: true)
        let text = entries.map { "\($0.0)\t\($0.1)" }.joined(separator: "\n") + (entries.isEmpty ? "" : "\n")
        try? text.write(to: manifestURL, atomically: true, encoding: .utf8)
    }

    static func removeManifestEntry(kind: String, orig: String) {
        var entries = readManifest()
        entries.removeAll { $0.0 == kind && $0.1 == orig }
        writeManifest(entries)
    }

    // MARK: Сканирование

    static func scanPlugins(full: Bool) -> [Plugin] {
        var candidates = Set<String>()
        let md = mdfindPaths()
        if full || md.isEmpty {
            candidates.formUnion(md)
            candidates.formUnion(fullScanPaths())
        } else {
            candidates.formUnion(md)
        }

        var realPaths = Set<String>()
        for p in candidates {
            if isExcluded(p) { continue }
            guard let attrs = try? fm.attributesOfItem(atPath: p),
                  let type = attrs[.type] as? FileAttributeType else { continue }
            if type == .typeSymbolicLink { continue }
            realPaths.insert(p)
        }

        var linkMap: [String: String] = [:]
        var broken: [String] = []
        for (dir, _) in standardDirs {
            guard let names = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for name in names {
                let p = dir + "/" + name
                guard let attrs = try? fm.attributesOfItem(atPath: p),
                      let type = attrs[.type] as? FileAttributeType else { continue }
                if type == .typeSymbolicLink {
                    guard let dest = try? fm.destinationOfSymbolicLink(atPath: p) else { continue }
                    let abs = dest.hasPrefix("/") ? dest : (dir as NSString).appendingPathComponent(dest)
                    let resolved = URL(fileURLWithPath: abs).resolvingSymlinksInPath().path
                    if fm.fileExists(atPath: abs) && isPluginExtension((abs as NSString).pathExtension) {
                        linkMap[resolved] = p
                        realPaths.insert(resolved)
                    } else {
                        broken.append(p)
                    }
                } else if isPluginExtension((p as NSString).pathExtension) {
                    realPaths.insert(p)
                }
            }
        }

        realPaths = realPaths.filter { !isExcluded($0) && fm.fileExists(atPath: $0) }

        var categoryMap: [String: String] = [:]
        for p in realPaths where (p as NSString).pathExtension.lowercased() == "component" {
            let info = infoDict(stored: p)
            if let c = categoryFromInfo(info) { categoryMap[baseName((p as NSString).lastPathComponent)] = c }
        }

        var dict: [String: Plugin] = [:]
        for p in realPaths {
            if let plugin = makePlugin(path: p, stored: p, enabled: true, broken: false,
                                       link: linkMap[p], categoryMap: categoryMap) {
                dict[p] = plugin
            }
        }
        for p in broken {
            if let plugin = makePlugin(path: p, stored: p, enabled: true, broken: true,
                                       link: nil, categoryMap: categoryMap) {
                dict[p] = plugin
            }
        }
        for (kind, orig) in readManifest() {
            let name = (orig as NSString).lastPathComponent
            let stored = disabledRoot.appendingPathComponent(kind).appendingPathComponent(name).path
            let exists = fm.fileExists(atPath: stored)
            let attrs = try? fm.attributesOfItem(atPath: stored)
            let isLink = (attrs?[.type] as? FileAttributeType) == .typeSymbolicLink
            if exists || isLink {
                if let plugin = makePlugin(path: orig, stored: stored, enabled: false, broken: false,
                                           link: nil, categoryMap: categoryMap) {
                    dict[orig] = plugin
                }
            }
        }

        return dict.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: Включение / выключение

    static func toggle(_ p: Plugin) -> Bool {
        if p.enabled {
            let actual = p.isLinked ? p.link : p.path
            let attrs = try? fm.attributesOfItem(atPath: actual)
            let exists = fm.fileExists(atPath: actual) || (attrs?[.type] as? FileAttributeType) == .typeSymbolicLink
            guard exists else { return false }
            let kind = kind(forFormat: p.format)
            let dir = disabledRoot.appendingPathComponent(kind, isDirectory: true)
            let dest = dir.appendingPathComponent((actual as NSString).lastPathComponent)
            if fm.fileExists(atPath: dest.path) { return false }
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            do { try fm.moveItem(atPath: actual, toPath: dest.path) } catch { return false }
            var entries = readManifest()
            entries.removeAll { $0.0 == kind && $0.1 == actual }
            entries.append((kind, actual))
            writeManifest(entries)
            return true
        } else {
            let dest = p.path
            let attrs = try? fm.attributesOfItem(atPath: p.stored)
            let exists = fm.fileExists(atPath: p.stored) || (attrs?[.type] as? FileAttributeType) == .typeSymbolicLink
            guard exists else { return false }
            let parent = (dest as NSString).deletingLastPathComponent
            try? fm.createDirectory(atPath: parent, withIntermediateDirectories: true)
            if fm.fileExists(atPath: dest) { return false }
            do { try fm.moveItem(atPath: p.stored, toPath: dest) } catch { return false }
            removeManifestEntry(kind: kind(forFormat: p.format), orig: dest)
            return true
        }
    }

    // MARK: Ссылки и удаление

    static func linkPaths(to actual: String) -> [String] {
        var result: [String] = []
        let canonical = URL(fileURLWithPath: actual).resolvingSymlinksInPath().path
        for (dir, _) in standardDirs {
            guard let names = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for name in names {
                let p = dir + "/" + name
                guard let attrs = try? fm.attributesOfItem(atPath: p),
                      let type = attrs[.type] as? FileAttributeType,
                      type == .typeSymbolicLink else { continue }
                guard let dest = try? fm.destinationOfSymbolicLink(atPath: p) else { continue }
                let abs = dest.hasPrefix("/") ? dest : (dir as NSString).appendingPathComponent(dest)
                let resolved = URL(fileURLWithPath: abs).resolvingSymlinksInPath().path
                if resolved == canonical || abs == actual { result.append(p) }
            }
        }
        return result
    }

    static func timestamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }

    static func delete(_ items: [Plugin]) -> CoreDeleteResult {
        var result = CoreDeleteResult()
        for p in items {
            let actual = p.enabled ? p.path : p.stored
            let attrs = try? fm.attributesOfItem(atPath: actual)
            let exists = fm.fileExists(atPath: actual) || (attrs?[.type] as? FileAttributeType) == .typeSymbolicLink
            guard exists else {
                result.failed.append(p.path)
                continue
            }
            let links = linkPaths(to: actual)
            var trashed = false
            do {
                try fm.trashItem(at: URL(fileURLWithPath: actual), resultingItemURL: nil)
                trashed = true
            } catch {}
            if trashed {
                result.ok += 1
                result.trashed += 1
                for link in links { try? fm.removeItem(atPath: link) }
                removeManifestEntry(kind: kind(forFormat: p.format), orig: p.path)
                continue
            }
            try? fm.createDirectory(at: deletedRoot, withIntermediateDirectories: true)
            let name = (actual as NSString).lastPathComponent
            let dest = deletedRoot.appendingPathComponent("\(timestamp())-\(UUID().uuidString.prefix(6))-\(name)")
            do {
                try fm.moveItem(atPath: actual, toPath: dest.path)
                result.ok += 1
                result.folder += 1
                for link in links { try? fm.removeItem(atPath: link) }
                removeManifestEntry(kind: kind(forFormat: p.format), orig: p.path)
            } catch {
                result.failed.append(p.path)
            }
        }
        return result
    }

    // MARK: Перенос VST3/VST на внешний диск

    static func moveToVault(_ plugins: [Plugin], target: String) -> CoreMoveResult {
        var result = CoreMoveResult()
        let targetURL = URL(fileURLWithPath: target, isDirectory: true)
        for p in plugins {
            guard p.format == "VST3" || p.format == "VST" else { continue }
            guard p.enabled && !p.isLinked && !p.broken else { continue }
            guard p.path.hasPrefix("/Library/Audio/Plug-Ins/")
                || p.path.hasPrefix(home + "/Library/Audio/Plug-Ins/") else { continue }
            let src = p.path
            guard fm.fileExists(atPath: src) else { continue }
            let kind = p.format
            let dir = targetURL.appendingPathComponent(kind, isDirectory: true)
            let dst = dir.appendingPathComponent((src as NSString).lastPathComponent)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            if fm.fileExists(atPath: dst.path) {
                result.failed.append(src)
                continue
            }
            do {
                try fm.copyItem(atPath: src, toPath: dst.path)
            } catch {
                result.failed.append(src)
                continue
            }
            let backup = src + ".__vault_backup__" + UUID().uuidString
            do {
                try fm.moveItem(atPath: src, toPath: backup)
            } catch {
                try? fm.removeItem(atPath: dst.path)
                result.failed.append(src)
                continue
            }
            do {
                try fm.createSymbolicLink(atPath: src, withDestinationPath: dst.path)
                try? fm.removeItem(atPath: backup)
                result.moved += 1
            } catch {
                try? fm.moveItem(atPath: backup, toPath: src)
                try? fm.removeItem(atPath: dst.path)
                result.failed.append(src)
            }
        }
        return result
    }

    // MARK: Починка AU-ссылок

    static func repairAU() -> Int {
        var fixed = 0
        for (dir, kind) in standardDirs where kind == "Components" {
            guard let names = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for name in names {
                let link = dir + "/" + name
                guard let attrs = try? fm.attributesOfItem(atPath: link),
                      let type = attrs[.type] as? FileAttributeType,
                      type == .typeSymbolicLink else { continue }
                guard let dest = try? fm.destinationOfSymbolicLink(atPath: link) else { continue }
                let abs = dest.hasPrefix("/") ? dest : (dir as NSString).appendingPathComponent(dest)
                guard fm.fileExists(atPath: abs) else { continue }
                let backup = link + ".__vault_linksave__" + UUID().uuidString
                do {
                    try fm.moveItem(atPath: link, toPath: backup)
                } catch { continue }
                do {
                    try fm.copyItem(atPath: abs, toPath: link)
                    try? fm.removeItem(atPath: backup)
                    fixed += 1
                } catch {
                    try? fm.moveItem(atPath: backup, toPath: link)
                }
            }
        }
        return fixed
    }
}
