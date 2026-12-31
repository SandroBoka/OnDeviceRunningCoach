import Foundation
import ZIPFoundation

enum HealthFiles {
    static func prepare(_ directory: URL) throws {
        var url = directory
        let files = FileManager.default
        try files.createDirectory(
            at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }

    static func checkSpace(_ directory: URL, bytes: Int64 = 0) throws {
        let values = try directory.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey,
        ])
        guard
            let space = values.volumeAvailableCapacityForImportantUsage
                ?? values.volumeAvailableCapacity.map(Int64.init),
            space > bytes + 128 * 1024 * 1024
        else { throw HealthFailure.space }
    }
}

/// Only a private, generated URL is ever written. No ZIP path is used as a destination.
struct HealthArchive {

    private static let chunk = 256 * 1024
    private static let maximumXML: Int64 = 8 * 1024 * 1024 * 1024
    private let progress: HealthProgressReporter

    init(progress: HealthProgressReporter) { self.progress = progress }

    func stage(_ url: URL, in directory: URL) throws -> URL {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let destination = directory.appending(component: "input.xml")
        let kind = url.pathExtension.lowercased()
        guard ["zip", "xml"].contains(kind) else { throw HealthFailure.unsupported }
        let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard attributes.isRegularFile == true, attributes.isSymbolicLink != true else {
            throw HealthFailure.unavailable
        }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let size = try input.seekToEnd()
        guard size > 0 else { throw HealthFailure.empty }
        guard size <= UInt64(Self.maximumXML) else { throw HealthFailure.limit }
        try input.seek(toOffset: 0)

        do {
            if kind == "zip" {
                let count = try Self.entryCount(input, size: size)
                let archive = try Archive(url: url, accessMode: .read)
                let entry = try select(in: archive, expected: count)
                try write(to: destination, size: entry.uncompressedSize) { consume in
                    let crc = try archive.extract(entry, bufferSize: Self.chunk, consumer: consume)
                    guard crc == entry.checksum else { throw HealthFailure.archive }
                }
            } else {
                try write(to: destination, size: size) { consume in
                    while true {
                        let data = try autoreleasepool { try input.read(upToCount: Self.chunk) }
                        guard let data, !data.isEmpty else { break }
                        try consume(data)
                    }
                }
            }
        } catch {
            try Task.checkCancellation()
            throw HealthFailure.classify(error, fallback: kind == "zip" ? .archive : .unavailable)
        }

        // Check the private copy again before parsing. The picked file can change during a read.
        let staged = try FileHandle(forReadingFrom: destination)
        defer { try? staged.close() }
        let prefix = try staged.read(upToCount: Self.chunk) ?? Data()
        guard try Self.healthRoot(prefix) else { throw HealthFailure.unsupported }
        return destination
    }

    private func write(to url: URL, size: UInt64, read: (@escaping (Data) throws -> Void) throws -> Void)
        throws
    {
        guard size <= UInt64(Self.maximumXML) else { throw HealthFailure.limit }
        guard size > 0 else { throw HealthFailure.empty }
        let directory = url.deletingLastPathComponent()
        try HealthFiles.checkSpace(directory, bytes: Int64(size))
        try Data().write(to: url, options: .completeFileProtection)
        let output = try FileHandle(forWritingTo: url)
        defer { try? output.close() }
        var written: Int64 = 0
        var checkAt: Int64 = 64 * 1024 * 1024
        try progress.update(.extracting, 0)
        try read { data in
            try Task.checkCancellation()
            written += Int64(data.count)
            guard written <= Self.maximumXML, written <= Int64(size) else { throw HealthFailure.archive }
            if written >= checkAt {
                try HealthFiles.checkSpace(directory, bytes: Int64(size) - written)
                checkAt = written + 64 * 1024 * 1024
            }
            try output.write(contentsOf: data)
            try progress.update(.extracting, Double(written) / Double(size))
        }
        guard written == Int64(size) else { throw HealthFailure.archive }
        try output.synchronize()
    }

    private func select(in archive: Archive, expected: Int) throws -> Entry {
        var candidates: [Entry] = []
        var count = 0
        for entry in archive {
            try Task.checkCancellation()
            count += 1
            guard count <= expected else { throw HealthFailure.archive }
            let path = entry.path
            let components = path.lowercased().split(separator: "/")
            guard !path.hasPrefix("/"), !path.contains("\\"), !path.contains("\0"),
                !path.contains(":"), !components.contains(".."), !components.contains("."),
                components.count <= 32, path.utf8.count <= 4096,
                entry.type != .symlink
            else { throw HealthFailure.archive }
            guard entry.type == .file, let name = components.last, name.hasSuffix(".xml"),
                !components.contains(where: {
                    $0.hasPrefix(".") || $0 == "__macosx" || $0 == "workout-routes"
                        || $0 == "electrocardiograms"
                }),
                name != "export_cda.xml"
            else { continue }
            guard candidates.count < 64 else { throw HealthFailure.limit }
            candidates.append(entry)
        }
        // ZIPFoundation stops iteration on encrypted or malformed directory entries.
        guard count == expected else { throw HealthFailure.archive }
        let preferred = candidates.filter { $0.path.lowercased().split(separator: "/").last == "export.xml" }
        if let match = try uniqueHealthEntry(preferred, in: archive) { return match }
        let remaining = candidates.filter { $0.path.lowercased().split(separator: "/").last != "export.xml" }
        guard let match = try uniqueHealthEntry(remaining, in: archive) else {
            throw HealthFailure.unsupported
        }
        return match
    }

    private enum Probe: Error { case complete }

    private func uniqueHealthEntry(_ entries: [Entry], in archive: Archive) throws -> Entry? {
        var match: Entry?
        for entry in entries {
            var prefix = Data()
            do {
                _ = try archive.extract(entry, bufferSize: Self.chunk, skipCRC32: true) { data in
                    try Task.checkCancellation()
                    prefix.append(data.prefix(Self.chunk - prefix.count))
                    if prefix.count == Self.chunk { throw Probe.complete }
                }
            } catch Probe.complete {}
            if try Self.healthRoot(prefix) {
                guard match == nil else { throw HealthFailure.ambiguous }
                match = entry
            }
        }
        return match
    }

    private static func healthRoot(_ prefix: Data) throws -> Bool {
        // Require the real root in a bounded UTF-8 prologue. A DTD can only precede
        // that root. Permit Apple's inline ELEMENT / ATTLIST declarations.
        guard !prefix.contains(0) else { throw HealthFailure.unsafe }
        let text = String(decoding: prefix, as: UTF8.self)
        guard !text.contains("<!ENTITY"),
            text.range(
                of: #"<!(?:DOCTYPE|NOTATION)\s+[^>\[]*\b(?:SYSTEM|PUBLIC)\b"#, options: .regularExpression)
                == nil,
            text.range(
                of: #"<\?xml\s+[^>]*encoding\s*=\s*['"](?![Uu][Tt][Ff]-?8['"])"#, options: .regularExpression)
                == nil
        else { throw HealthFailure.unsafe }
        let probe = HealthRootProbe()
        let parser = XMLParser(data: prefix)
        parser.delegate = probe
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        _ = parser.parse()
        return probe.valid
    }

    /// Check the end record independently so a truncated enumeration cannot
    /// masquerade as an archive with fewer entries. Includes ZIP64 counts.
    private static func entryCount(_ input: FileHandle, size: UInt64) throws -> Int {
        let offset = size - min(size, 65_577)
        try input.seek(toOffset: offset)
        guard let tail = try input.read(upToCount: 65_577), tail.count >= 22 else {
            throw HealthFailure.archive
        }
        func number(_ bytes: Data, _ index: Int, _ length: Int) -> UInt64 {
            var result: UInt64 = 0
            for i in 0..<length { result |= UInt64(bytes[index + i]) << (8 * i) }
            return result
        }
        for i in stride(from: tail.count - 22, through: 0, by: -1) where tail[i] == 0x50 {
            guard number(tail, i, 4) == 0x06054b50, i + 22 + Int(number(tail, i + 20, 2)) == tail.count else {
                continue
            }
            guard number(tail, i + 4, 4) == 0 else { throw HealthFailure.archive }
            var count = number(tail, i + 10, 2)
            if i >= 20, number(tail, i - 20, 4) == 0x07064b50 {
                let position = number(tail, i - 12, 8)
                guard size >= 56, position <= size - 56 else { throw HealthFailure.archive }
                try input.seek(toOffset: position)
                guard let record = try input.read(upToCount: 56), record.count == 56,
                    number(record, 0, 4) == 0x06064b50, number(record, 16, 8) == 0,
                    number(record, 48, 8) < size
                else { throw HealthFailure.archive }
                count = number(record, 32, 8)
            }
            guard count <= 50_000 else { throw HealthFailure.limit }
            return Int(count)
        }
        throw HealthFailure.archive
    }

}

private final class HealthRootProbe: NSObject, XMLParserDelegate {

    var valid = false

    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
        qualifiedName: String?, attributes: [String: String]
    ) {
        valid = name == "HealthData"
        parser.abortParsing()
    }

}
