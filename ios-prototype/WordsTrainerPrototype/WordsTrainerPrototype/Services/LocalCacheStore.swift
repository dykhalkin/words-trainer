import Foundation
import Security

/// Persists server bootstrap snapshots, offline review outbox, and connection settings on device.
final class LocalCacheStore {
    private let fileManager = FileManager.default
    private let configKey = "words_trainer.server_connection_config.v1"

    private var supportDirectory: URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let dir = base.appendingPathComponent("WordsTrainerCache", isDirectory: true)
        if !fileManager.fileExists(atPath: dir.path) {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private var bootstrapURL: URL {
        supportDirectory.appendingPathComponent("bootstrap_cache.json")
    }

    private var outboxURL: URL {
        supportDirectory.appendingPathComponent("offline_outbox.json")
    }

    func loadConfig() -> ServerConnectionConfig {
        guard let data = UserDefaults.standard.data(forKey: configKey),
              var config = try? JSONDecoder().decode(ServerConnectionConfig.self, from: data) else {
            return ServerConnectionConfig()
        }
        if config.bearerToken.isEmpty {
            config.bearerToken = KeychainToken.load() ?? ""
        } else {
            saveConfig(config) // Versions up to 0.2.0 kept the token in the settings.
        }
        return config
    }

    func saveConfig(_ config: ServerConnectionConfig) {
        var stored = config
        if KeychainToken.save(config.bearerToken) {
            stored.bearerToken = ""
        }
        if let data = try? JSONEncoder().encode(stored) {
            UserDefaults.standard.set(data, forKey: configKey)
        }
    }

    func loadBootstrapCache() -> CachedBootstrapEnvelope? {
        guard let data = try? Data(contentsOf: bootstrapURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(CachedBootstrapEnvelope.self, from: data)
    }

    func saveBootstrapCache(_ payload: BootstrapResponseDTO) {
        let envelope = CachedBootstrapEnvelope(cachedAt: Date(), payload: payload)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(envelope) {
            try? data.write(to: bootstrapURL, options: .atomic)
        }
    }

    func clearBootstrapCache() {
        try? fileManager.removeItem(at: bootstrapURL)
    }

    func loadOutbox() -> OfflineOutbox {
        guard let data = try? Data(contentsOf: outboxURL),
              let outbox = try? JSONDecoder().decode(OfflineOutbox.self, from: data) else {
            return OfflineOutbox()
        }
        return outbox
    }

    func saveOutbox(_ outbox: OfflineOutbox) {
        if let data = try? JSONEncoder().encode(outbox) {
            try? data.write(to: outboxURL, options: .atomic)
        }
    }
}

/// The access token, kept in the Keychain and only on this device.
enum KeychainToken {
    private static let query: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "words_trainer.server_token",
        kSecAttrAccount: "default"
    ]

    static func load() -> String? {
        var item: CFTypeRef?
        let request = query.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ token: String) -> Bool {
        let deleted = SecItemDelete(query as CFDictionary)
        guard !token.isEmpty else { return deleted == errSecSuccess || deleted == errSecItemNotFound }
        let item = query.merging([
            kSecValueData: Data(token.utf8),
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]) { $1 }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}
