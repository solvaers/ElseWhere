import Foundation

/// Keeps the imported pairing file in the app's Application Support folder.
enum PairingStore {
    private static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("pairing.plist")
    }

    static var data: Data? { try? Data(contentsOf: fileURL) }

    static var isPresent: Bool { FileManager.default.fileExists(atPath: fileURL.path) }

    /// Validates and stores a pairing file picked in Files or opened via "Open in".
    static func importFile(at url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        // A coordinated read also downloads files that live only in iCloud.
        var readError: NSError?
        var result: Result<Data, Error> = .failure(DeviceError(step: L("Файл"), code: -1, message: L("не удалось прочитать")))
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &readError) { readURL in
            result = Result { try Data(contentsOf: readURL) }
        }
        if let readError { throw readError }
        try save(try result.get())
    }

    /// Accepts the pairing plist as XML/binary data, or the same plist
    /// base64-encoded (some tools export or copy it that way).
    static func save(_ raw: Data) throws {
        let data = try normalize(raw)
        try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func save(text: String) throws {
        try save(Data(text.trimmingCharacters(in: .whitespacesAndNewlines).utf8))
    }

    private static func normalize(_ raw: Data) throws -> Data {
        if (try? validate(raw)) != nil { return raw }
        if let fixed = fixRemoteKeys(raw), (try? validate(fixed)) != nil { return fixed }
        if let text = String(data: raw, encoding: .utf8)?
            .components(separatedBy: .whitespacesAndNewlines).joined(),
           let decoded = Data(base64Encoded: text), (try? validate(decoded)) != nil {
            return decoded
        }
        do {
            try validate(raw)
        } catch {
            throw DeviceError(step: "Pairing file", code: -1, message: describe(raw))
        }
        return raw
    }

    /// Remote pairing files store an Ed25519 key pair. Some tools write the
    /// 64-byte form (seed followed by the public key); idevice wants the 32-byte
    /// seed, so trim it.
    private static func fixRemoteKeys(_ raw: Data) -> Data? {
        guard var dict = (try? PropertyListSerialization.propertyList(from: raw, format: nil)) as? [String: Any],
              dict["identifier"] != nil else { return nil }
        var changed = false
        for key in ["private_key", "public_key"] {
            if let value = dict[key] as? Data, value.count == 64 {
                dict[key] = key == "private_key" ? value.prefix(32) : value.suffix(32)
                changed = true
            }
        }
        guard changed else { return nil }
        return try? PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
    }

    /// Says what the file looks like without revealing any key material:
    /// only the format and the names of its top-level keys.
    private static func describe(_ raw: Data) -> String {
        var format = PropertyListSerialization.PropertyListFormat.xml
        guard let plist = try? PropertyListSerialization.propertyList(from: raw, format: &format) else {
            let head = String(data: raw.prefix(16), encoding: .utf8)?
                .filter { $0.isLetter || $0 == "<" || $0 == "{" || $0 == "?" } ?? ""
            return L("это не plist (%@ байт, начало: «%@»)", "\(raw.count)", "\(head)")
        }
        guard let dict = plist as? [String: Any] else {
            return L("plist, но внутри не словарь (%@)", "\(type(of: plist))")
        }
        let keys = dict.keys.sorted().map { key in
            if let data = dict[key] as? Data { return L("%@ (%@ байт)", "\(key)", "\(data.count)") }
            return key
        }.joined(separator: ", ")
        return L("это plist другого формата. Ключи: %@", "\(keys)")
    }

    static func remove() {
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// Picks up a pairing file dropped into the app's Documents folder through
    /// Finder or the Files app, then deletes the copy there.
    static func importFromDocuments() -> Bool {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let files = (try? FileManager.default.contentsOfDirectory(
            at: docs, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles])) ?? []
        for file in files {
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size > 0, size < 1_000_000 else { continue }
            if let data = try? Data(contentsOf: file), (try? save(data)) != nil {
                try? FileManager.default.removeItem(at: file)
                return true
            }
        }
        return false
    }

    private static func validate(_ data: Data) throws {
        guard PairingKind.detect(data) != nil else {
            throw DeviceError(step: "Pairing file", code: -1, message: L("формат не распознан"))
        }
    }
}
