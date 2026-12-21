import Foundation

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
              let config = try? JSONDecoder().decode(ServerConnectionConfig.self, from: data) else {
            return ServerConnectionConfig()
        }
        return config
    }

    func saveConfig(_ config: ServerConnectionConfig) {
        if let data = try? JSONEncoder().encode(config) {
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
