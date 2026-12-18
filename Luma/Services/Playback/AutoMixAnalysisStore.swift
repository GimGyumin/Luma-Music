// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import CryptoKit
import Foundation

/// One utility decoder at a time. File identity and the algorithm version fence results.
actor AutoMixAnalysisStore {
    static let shared = AutoMixAnalysisStore(limit: 24, directory: FileManager.default
        .urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("AutoMix", isDirectory: true))
    private static let algorithmVersion = 5

    private struct Key: Codable, Hashable {
        let server: UUID
        let account: String
        let track: String
        let path: String
        let size: Int
        let modified: TimeInterval
        let version: Int
    }

    private struct Entry: Codable {
        let key: Key
        let analysis: AutoMixAnalysis
    }

    private let limit: Int
    private let directory: URL?
    private var entries: [Entry]?
    private var worker: (id: UUID, cancel: @Sendable () -> Void, wait: @Sendable () async -> Void)?
    private var cacheGeneration = 0

    init(limit: Int, directory: URL? = nil) {
        self.limit = max(1, min(64, limit))
        self.directory = directory
    }

    func analysis(for url: URL, server: UUID, account: String, track: String) async -> AutoMixAnalysis? {
        guard !Task.isCancelled, let key = Self.key(for: url, server: server, account: account, track: track) else { return nil }
        if entries == nil { entries = load() }
        if let cached = entries?.first(where: { $0.key == key }) { return cached.analysis }
        let generation = cacheGeneration
        let result = await performAnalysis {
            await AutoMixAnalysisPipeline.analyze(url: url)
        }
        guard !Task.isCancelled, generation == cacheGeneration, let result,
              Self.key(for: url, server: server, account: account, track: track) == key else { return nil }
        entries?.removeAll { $0.key.server == key.server && $0.key.account == key.account && $0.key.track == key.track }
        entries?.insert(Entry(key: key, analysis: result), at: 0)
        if let count = entries?.count, count > limit { entries?.removeLast(count - limit) }
        persist()
        return result
    }

    func analyzeStreamWindows(outgoing: [Float], incoming: [Float], sampleRate: Double) async
        -> (outgoing: AutoMixAnalysis, incoming: AutoMixAnalysis)? {
        await performAnalysis {
            do {
                let tail = try AutoMixAnalyzer.analyze(samples: outgoing, sampleRate: sampleRate)
                try Task.checkCancellation()
                let head = try AutoMixAnalyzer.analyze(samples: incoming, sampleRate: sampleRate)
                return (outgoing: tail, incoming: head)
            } catch {
                return nil
            }
        }
    }

    private func performAnalysis<Result: Sendable>(
        _ analyze: @escaping @Sendable () async -> Result?
    ) async -> Result? {
        // Still one decoder at a time, but a busy worker must not silently drop
        // the next pair's transition.
        while let current = worker {
            await current.wait()
            if worker?.id == current.id { worker = nil }
            if Task.isCancelled { return nil }
        }
        guard Self.analysisAllowed, !Task.isCancelled else { return nil }
        let id = UUID()
        let task = Task<Result?, Never>.detached(priority: .utility) {
            await analyze()
        }
        worker = (id, { task.cancel() }, { _ = await task.value })
        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if worker?.id == id { worker = nil }
        return Task.isCancelled || task.isCancelled ? nil : result
    }

    private var recordURL: URL? { directory?.appendingPathComponent("analysis-v\(Self.algorithmVersion).json") }

    private func load() -> [Entry] {
        guard let recordURL, let size = try? recordURL.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= 2_000_000, let data = try? Data(contentsOf: recordURL),
              let saved = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        return Array(saved.prefix(limit))
    }

    private func persist() {
        guard let directory, let recordURL, let entries, let data = try? JSONEncoder().encode(entries),
              data.count <= 2_000_000 else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: recordURL, options: .atomic)
        } catch {
            // The bounded memory cache still serves this session.
        }
    }

    private static func key(for url: URL, server: UUID, account: String, track: String) -> Key? {
        guard url.isFileURL, let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = values.fileSize, let modified = values.contentModificationDate else { return nil }
        return Key(server: server, account: digest(account), track: track, path: digest(url.standardizedFileURL.path), size: size,
                   modified: modified.timeIntervalSince1970, version: algorithmVersion)
    }

    private static func digest(_ value: String) -> String {
        Data(SHA256.hash(data: Data(value.utf8))).base64EncodedString()
    }

    nonisolated static var analysisAllowed: Bool {
        let budget = LumaPerformance.budget
        return !budget.isLowPowerMode && !budget.thermalPressure.requiresBackOff && !budget.isMemoryPressured
    }
}
