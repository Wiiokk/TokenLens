import Foundation

extension HarnessParser {
    /// Migrations leave older generations beside the live file. Share the ledger's selection rule.
    static func isCurrentGeneration(_ url: URL) -> Bool {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey]
        guard let siblings = try? FileManager.default.contentsOfDirectory(at: url.deletingLastPathComponent(),
                includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) else { return false }
        let entries: [(URL, Date, Int)] = siblings.compactMap { file in
            guard acceptsFile(file.path), let info = try? file.resourceValues(forKeys: keys),
                  info.isRegularFile == true, info.isSymbolicLink != true, let date = info.contentModificationDate else { return nil }
            return (file, date, 0)
        }
        return currentFiles(entries).contains { $0.0.path == url.path }
    }

    static func acceptsFile(_ path: String) -> Bool {
        path.hasSuffix(".jsonl") || path.hasSuffix(".jsonl.zst") || path.hasSuffix(".jsonl.zstd")
    }

    /// The writer appends independent zstd frames. A decoder ending mid-frame must never
    /// publish its partial output or advance the physical cursor. Oversize appends use the full scan.
    static func decodeFrames(at url: URL, from offset: Int, identity: LedgerFileIdentity,
                             limit: Int, binary: String) -> Data? {
        guard !Task.isCancelled, let input = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? input.close() }
        do {
            try input.seek(toOffset: UInt64(offset))
            guard try input.read(upToCount: 4) == Data([0x28, 0xb5, 0x2f, 0xfd]) else { return nil }
            try input.seek(toOffset: UInt64(offset))
        } catch { return nil }
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["-dcq", "-M32MB"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let reader = output.fileHandleForReading
        defer {
            try? reader.close()
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
        }
        var plain = Data()
        do {
            while !Task.isCancelled, let chunk = try reader.read(upToCount: 64 * 1024), !chunk.isEmpty {
                guard plain.count <= limit - chunk.count else { return nil }
                plain.append(chunk)
            }
        } catch { return nil }
        guard !Task.isCancelled else { return nil }
        process.waitUntilExit()
        guard process.terminationStatus == 0, LedgerFileIdentity(url) == identity, plain.last == 0x0a else { return nil }
        return plain
    }
}
