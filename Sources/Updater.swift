import Cocoa
import CryptoKit
import Security

// MARK: - Версии

enum VersionCompare {
    static func parts(_ s: String) -> [Int] {
        let cleaned = s.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = cleaned.split(separator: ".").map { part -> Int in
            let digits = part.prefix { $0.isNumber }
            return Int(digits) ?? 0
        }
        return parts.isEmpty ? [0] : Array(parts)
    }

    /// true, если версия a новее версии b
    static func isNewer(_ a: String, than b: String) -> Bool {
        let pa = parts(a), pb = parts(b)
        let n = max(pa.count, pb.count)
        for i in 0..<n {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}

struct AppRelease {
    let version: String
    let tag: String
    let notes: String
    let assetName: String
    let assetURL: URL
    let signatureURL: URL?
    let pageURL: URL
}

// MARK: - Проверка и установка обновлений

final class GitHubUpdater {
    static let shared = GitHubUpdater()
    static let repository = "mrstbron-creator/plugin-vault"
    static let bundleIdentifier = "com.pluginvault.app"

    var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0"
    }

    private var checking = false

    /// Спрашивает GitHub о последнем релизе.
    /// Возвращает nil, если установлена последняя версия.
    func check(completion: @escaping (Result<AppRelease?, Error>) -> Void) {
        guard !checking else { return }
        checking = true

        guard let url = URL(string: "https://api.github.com/repos/\(Self.repository)/releases/latest") else {
            checking = false
            completion(.failure(NSError(domain: "PluginVaultUpdate", code: 1,
                                        userInfo: [NSLocalizedDescriptionKey: "Некорректный адрес GitHub"])))
            return
        }

        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("PluginVault/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15

        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            guard let self else { return }
            self.checking = false

            if let error = error {
                DispatchQueue.main.async { completion(.failure(error)) }
                return
            }
            guard let http = response as? HTTPURLResponse, http.statusCode == 200, let data = data else {
                let e = NSError(domain: "PluginVaultUpdate", code: 2,
                                userInfo: [NSLocalizedDescriptionKey: "GitHub вернул ошибку"])
                DispatchQueue.main.async { completion(.failure(e)) }
                return
            }

            guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                let e = NSError(domain: "PluginVaultUpdate", code: 3,
                                userInfo: [NSLocalizedDescriptionKey: "Не удалось разобрать ответ GitHub"])
                DispatchQueue.main.async { completion(.failure(e)) }
                return
            }

            let tag = (json["tag_name"] as? String) ?? ""
            let version = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            let assets = (json["assets"] as? [[String: Any]]) ?? []
            let zip = assets.first { ($0["name"] as? String)?.lowercased().hasSuffix(".zip") == true }
            let sig = assets.first { ($0["name"] as? String)?.lowercased().hasSuffix(".zip.sig") == true }

            guard let name = zip?["name"] as? String,
                  let urlString = zip?["browser_download_url"] as? String,
                  let assetURL = URL(string: urlString) else {
                let e = NSError(domain: "PluginVaultUpdate", code: 4,
                                userInfo: [NSLocalizedDescriptionKey: "В последнем релизе нет zip-файла"])
                DispatchQueue.main.async { completion(.failure(e)) }
                return
            }

            var signatureURL: URL?
            if let sigString = sig?["browser_download_url"] as? String {
                signatureURL = URL(string: sigString)
            }

            let release = AppRelease(
                version: version,
                tag: tag,
                notes: (json["body"] as? String) ?? "",
                assetName: name,
                assetURL: assetURL,
                signatureURL: signatureURL,
                pageURL: URL(string: (json["html_url"] as? String) ?? "") ?? url
            )

            DispatchQueue.main.async {
                if VersionCompare.isNewer(version, than: self.currentVersion) {
                    completion(.success(release))
                } else {
                    completion(.success(nil))
                }
            }
        }.resume()
    }

    // MARK: каталоги обновлений

    static var updatesDir: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PluginVault/Updates", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        return dir
    }

    static var statusURL: URL { updatesDir.appendingPathComponent("last-result.txt") }

    /// Возвращает сообщение о прошлой неудаче установки (если было) и удаляет файл.
    static func consumeStatus() -> String? {
        guard let text = try? String(contentsOf: statusURL, encoding: .utf8) else { return nil }
        try? FileManager.default.removeItem(at: statusURL)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "OK" { return nil }
        return trimmed
    }

    // MARK: подпись

    /// Проверяет Ed25519-подпись данных публичным ключом из ресурсов приложения.
    static func verifySignature(_ signature: Data, for data: Data) -> Bool {
        guard let keyURL = Bundle.main.url(forResource: "UpdatePublicKey", withExtension: "txt"),
              let text = try? String(contentsOf: keyURL, encoding: .utf8),
              let keyData = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData) else {
            return false
        }
        return key.isValidSignature(signature, for: data)
    }

    /// Проверяет криптографическую целостность подписи кода нового .app.
    static func verifyCode(_ url: URL) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, SecCSFlags(), &code) == errSecSuccess,
              let staticCode = code else { return false }
        return SecStaticCodeCheckValidity(staticCode,
                                          SecCSFlags(rawValue: kSecCSCheckAllArchitectures),
                                          nil) == errSecSuccess
    }

    // MARK: установка

    /// Скачивает релиз, проверяет EdDSA-подпись, распаковывает и подменяет приложение.
    func install(_ release: AppRelease,
                 progress: @escaping (String) -> Void,
                 completion: @escaping (Error?) -> Void) {
        let appURL = Bundle.main.bundleURL
        let parent = appURL.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parent.path) else {
            completion(NSError(domain: "PluginVaultUpdate", code: 5,
                               userInfo: [NSLocalizedDescriptionKey: "Нет прав на замену приложения в \(parent.path)"]))
            return
        }
        guard let signatureURL = release.signatureURL else {
            completion(NSError(domain: "PluginVaultUpdate", code: 10,
                               userInfo: [NSLocalizedDescriptionKey: "В релизе нет подписи. Обновление отклонено."]))
            return
        }

        progress("Скачиваю подпись…")
        URLSession.shared.dataTask(with: signatureURL) { sigData, sigResponse, sigError in
            if let sigError {
                DispatchQueue.main.async { completion(sigError) }
                return
            }
            guard let sigHTTP = sigResponse as? HTTPURLResponse, sigHTTP.statusCode == 200,
                  let sigData,
                  let sigText = String(data: sigData, encoding: .utf8),
                  let signature = Data(base64Encoded: sigText.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                let e = NSError(domain: "PluginVaultUpdate", code: 11,
                                userInfo: [NSLocalizedDescriptionKey: "Не удалось получить подпись релиза"])
                DispatchQueue.main.async { completion(e) }
                return
            }

            progress("Скачиваю обновление \(release.version)…")
            URLSession.shared.downloadTask(with: release.assetURL) { tmp, response, error in
                if let error = error {
                    DispatchQueue.main.async { completion(error) }
                    return
                }
                guard let http = response as? HTTPURLResponse, http.statusCode == 200, let tmp = tmp else {
                    let e = NSError(domain: "PluginVaultUpdate", code: 6,
                                    userInfo: [NSLocalizedDescriptionKey: "Не удалось скачать обновление"])
                    DispatchQueue.main.async { completion(e) }
                    return
                }

                guard let zipData = try? Data(contentsOf: tmp),
                      Self.verifySignature(signature, for: zipData) else {
                    let e = NSError(domain: "PluginVaultUpdate", code: 12,
                                    userInfo: [NSLocalizedDescriptionKey: "Подпись обновления недействительна. Установка отменена."])
                    DispatchQueue.main.async { completion(e) }
                    return
                }

                let fm = FileManager.default
                let work = Self.updatesDir.appendingPathComponent("unpack-\(UUID().uuidString)", isDirectory: true)
                do {
                    try fm.createDirectory(at: work, withIntermediateDirectories: true)
                    let zipURL = work.appendingPathComponent(release.assetName)
                    try fm.copyItem(at: tmp, to: zipURL)

                    DispatchQueue.main.async { progress("Распаковываю…") }
                    let ditto = Process()
                    ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                    ditto.arguments = ["-x", "-k", zipURL.path, work.path]
                    try ditto.run()
                    ditto.waitUntilExit()
                    guard ditto.terminationStatus == 0 else {
                        throw NSError(domain: "PluginVaultUpdate", code: 7,
                                      userInfo: [NSLocalizedDescriptionKey: "Не удалось распаковать обновление"])
                    }

                    let items = try fm.contentsOfDirectory(at: work, includingPropertiesForKeys: nil)
                    guard let newApp = items.first(where: { $0.pathExtension == "app" }) else {
                        throw NSError(domain: "PluginVaultUpdate", code: 8,
                                      userInfo: [NSLocalizedDescriptionKey: "В архиве нет приложения"])
                    }

                    let infoURL = newApp.appendingPathComponent("Contents/Info.plist")
                    let data = try Data(contentsOf: infoURL)
                    let plist = (try PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any]
                    guard (plist?["CFBundleIdentifier"] as? String) == Self.bundleIdentifier else {
                        throw NSError(domain: "PluginVaultUpdate", code: 9,
                                      userInfo: [NSLocalizedDescriptionKey: "Архив содержит другое приложение"])
                    }

                    guard Self.verifyCode(newApp) else {
                        throw NSError(domain: "PluginVaultUpdate", code: 13,
                                      userInfo: [NSLocalizedDescriptionKey: "Подпись кода приложения недействительна."])
                    }

                    try self.spawnInstaller(newApp: newApp, workDir: work)
                    DispatchQueue.main.async {
                        progress("Перезапускаю…")
                        completion(nil)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            NSApp.terminate(nil)
                        }
                    }
                } catch {
                    try? fm.removeItem(at: work)
                    DispatchQueue.main.async { completion(error) }
                }
            }.resume()
        }.resume()
    }

    /// Отдельный процесс: ждёт выхода приложения, подменяет .app и запускает заново.
    private func spawnInstaller(newApp: URL, workDir: URL) throws {
        let appPath = Bundle.main.bundleURL.path
        let dir = Self.updatesDir
        let scriptPath = dir.appendingPathComponent("update-\(UUID().uuidString).sh").path
        let logPath = dir.appendingPathComponent("update.log").path
        let statusPath = Self.statusURL.path

        let script = """
        #!/bin/bash
        APP=\(shQuote(appPath))
        NEW=\(shQuote(newApp.path))
        WORK=\(shQuote(workDir.path))
        STATUS=\(shQuote(statusPath))
        LOG=\(shQuote(logPath))
        PID=\(getpid())
        exec >>"$LOG" 2>&1
        for i in $(seq 1 200); do
          kill -0 "$PID" 2>/dev/null || break
          sleep 0.2
        done
        BACKUP="${APP}.backup-$(date +%s)"
        if ! mv "$APP" "$BACKUP" 2>/dev/null; then
          printf 'Не удалось переместить приложение (нет прав?)' > "$STATUS"
          open -n "$APP" 2>/dev/null
          exit 1
        fi
        if ! ditto "$NEW" "$APP" 2>/dev/null; then
          printf 'Не удалось скопировать новую версию' > "$STATUS"
          rm -rf "$APP"
          mv "$BACKUP" "$APP" 2>/dev/null
          open -n "$APP" 2>/dev/null
          exit 1
        fi
        if ! open -n "$APP" 2>/dev/null; then
          printf 'Новое приложение не запустилось, возвращена старая версия' > "$STATUS"
          rm -rf "$APP"
          mv "$BACKUP" "$APP" 2>/dev/null
          open -n "$APP" 2>/dev/null
          exit 1
        fi
        sleep 2
        if ! pgrep -f "$APP/Contents/MacOS/PluginVault" >/dev/null 2>&1; then
          printf 'Новое приложение завершилось при запуске, возвращена старая версия' > "$STATUS"
          pkill -f "$APP/Contents/MacOS/PluginVault" 2>/dev/null
          rm -rf "$APP"
          mv "$BACKUP" "$APP" 2>/dev/null
          open -n "$APP" 2>/dev/null
          exit 1
        fi
        printf 'OK' > "$STATUS"
        rm -rf "$BACKUP" "$WORK"
        rm -f "$0"
        exit 0
        """
        try script.write(toFile: scriptPath, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptPath)

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "nohup /bin/bash \(shQuote(scriptPath)) >>\(shQuote(logPath)) 2>&1 &"]
        try p.run()
        p.waitUntilExit()
    }
}
