import Foundation
import zlib
import CryptoKit

/// User-facing error for anything unsafe or malformed in an archive.
/// Messages are surfaced in the floating panel and in the event log.
enum ZipError: Error, CustomStringConvertible {
    case invalid(String)

    var description: String {
        switch self {
        case .invalid(let message): return message
        }
    }
}

struct ZipEntry {
    let index: Int
    let path: String          // normalized relative path, forward slashes only
    let name: String          // basename
    let directory: String     // dirname, "" when at archive root
    let size: UInt64          // uncompressed size
    let compressedSize: UInt64
    let crc32: UInt32
    let method: UInt16        // 0 = stored, 8 = deflate
    let localHeaderOffset: UInt64
}

/// Minimal, deliberately strict ZIP reader.
///
/// Design goals:
///  - never write outside the caller-provided cache directory
///  - reject path traversal, absolute paths, symlinks, duplicates, encryption,
///    unsupported compression, oversized entries and suspicious compression ratios
///  - verify size and CRC-32 of every extracted byte
///  - never modify the source archive (opened read-only, memory mapped)
final class ZipArchive {
    let url: URL
    let entries: [ZipEntry]      // files only, archive order
    let fileSize: Int

    private let data: Data
    private let view: ByteView

    static let maxTotalEntries = 5000
    static let maxFiles = 2000
    static let maxTotalUncompressed: UInt64 = 4 * 1024 * 1024 * 1024
    static let maxEntryUncompressed: UInt64 = 512 * 1024 * 1024
    static let maxRatioCheckSize: UInt64 = 32 * 1024 * 1024
    static let maxRatio = 400

    init(url: URL) throws {
        self.url = url
        let raw: Data
        do {
            raw = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw ZipError.invalid("无法读取压缩包：\(error.localizedDescription)")
        }
        self.data = raw
        self.fileSize = raw.count
        let v = ByteView(data: raw)
        self.view = v

        guard raw.count >= 22 else {
            throw ZipError.invalid("文件太小，不是有效的 ZIP 压缩包")
        }
        guard let eocd = ZipArchive.findEOCD(view: v, count: raw.count) else {
            throw ZipError.invalid("未找到 ZIP 目录结构（不是 ZIP 或文件已损坏）")
        }

        var totalEntries = UInt64(v.u16(eocd + 10))
        var entriesOnDisk = UInt64(v.u16(eocd + 8))
        var cdSize = UInt64(v.u32(eocd + 12))
        var cdOffset = UInt64(v.u32(eocd + 16))
        let diskNumber = v.u16(eocd + 4)
        let cdDisk = v.u16(eocd + 6)

        if diskNumber != 0 || cdDisk != 0 {
            if diskNumber == 0xFFFF || cdDisk == 0xFFFF {
                // ZIP64 – handled below
            } else {
                throw ZipError.invalid("不支持分卷 ZIP 压缩包")
            }
        }

        if diskNumber == 0xFFFF || cdDisk == 0xFFFF || totalEntries == 0xFFFF || entriesOnDisk == 0xFFFF
            || cdSize == 0xFFFFFFFF || cdOffset == 0xFFFFFFFF {
            let locator = eocd - 20
            guard locator >= 0, v.u32(locator) == 0x07064b50 else {
                throw ZipError.invalid("ZIP64 定位记录缺失，无法解析")
            }
            let z64Raw = v.u64(locator + 8)
            guard z64Raw <= UInt64(Int.max - 64) else { throw ZipError.invalid("ZIP64 偏移无效") }
            let z64 = Int(z64Raw)
            guard z64 >= 0, z64 + 56 <= raw.count, v.u32(z64) == 0x06064b50 else {
                throw ZipError.invalid("ZIP64 目录记录无效")
            }
            entriesOnDisk = v.u64(z64 + 24)
            totalEntries = v.u64(z64 + 32)
            cdSize = v.u64(z64 + 40)
            cdOffset = v.u64(z64 + 48)
        }

        guard totalEntries <= UInt64(ZipArchive.maxTotalEntries) else {
            throw ZipError.invalid("ZIP 条目过多（\(totalEntries) 个），超过安全上限 \(ZipArchive.maxTotalEntries)")
        }
        guard entriesOnDisk == totalEntries else {
            throw ZipError.invalid("不支持分卷 ZIP 压缩包")
        }
        let (cdEndU, overflow) = cdOffset.addingReportingOverflow(cdSize)
        guard !overflow, cdEndU <= UInt64(raw.count), cdOffset <= UInt64(raw.count) else {
            throw ZipError.invalid("ZIP 中央目录偏移超出文件范围")
        }
        let cdStart = Int(cdOffset)
        let cdEnd = Int(cdEndU)

        var p = cdStart
        var files: [ZipEntry] = []
        var seenPaths = Set<String>()
        var totalUncompressed: UInt64 = 0

        for idx in 0..<Int(totalEntries) {
            guard p + 46 <= cdEnd, v.u32(p) == 0x02014b50 else {
                throw ZipError.invalid("ZIP 中央目录损坏（第 \(idx + 1) 项）")
            }
            let madeBy = v.u16(p + 4)
            let flags = v.u16(p + 8)
            let method = v.u16(p + 10)
            let crc = v.u32(p + 16)
            var compSize = UInt64(v.u32(p + 20))
            var uncompSize = UInt64(v.u32(p + 24))
            let nameLen = Int(v.u16(p + 28))
            let extraLen = Int(v.u16(p + 30))
            let commentLen = Int(v.u16(p + 32))
            let diskStart = v.u16(p + 34)
            let extAttr = v.u32(p + 38)
            var localOffset = UInt64(v.u32(p + 42))

            let recordEnd = p + 46 + nameLen + extraLen + commentLen
            guard recordEnd <= cdEnd else {
                throw ZipError.invalid("ZIP 中央目录损坏（第 \(idx + 1) 项）")
            }
            let nameData = raw.subdata(in: (p + 46)..<(p + 46 + nameLen))
            let extraData = raw.subdata(in: (p + 46 + nameLen)..<(p + 46 + nameLen + extraLen))
            p = recordEnd

            // Name decoding: UTF-8 when flagged or valid, CP437-ish fallback otherwise.
            var rawName = String(data: nameData, encoding: .utf8)
            if rawName == nil { rawName = String(data: nameData, encoding: .isoLatin1) }
            guard let entryName = rawName, !entryName.isEmpty else {
                throw ZipError.invalid("ZIP 包含空文件名条目")
            }

            // ZIP64 extended information extra field (0x0001) carries 64-bit sizes / offset.
            if uncompSize == 0xFFFFFFFF || compSize == 0xFFFFFFFF || localOffset == 0xFFFFFFFF || diskStart == 0xFFFF {
                var ep = 0
                let eb = ByteView(data: extraData)
                while ep + 4 <= extraData.count {
                    let headerID = eb.u16(ep)
                    let size = Int(eb.u16(ep + 2))
                    ep += 4
                    guard ep + size <= extraData.count else { break }
                    if headerID == 0x0001 {
                        var q = ep
                        if uncompSize == 0xFFFFFFFF, q + 8 <= ep + size { uncompSize = eb.u64(q); q += 8 }
                        if compSize == 0xFFFFFFFF, q + 8 <= ep + size { compSize = eb.u64(q); q += 8 }
                        if localOffset == 0xFFFFFFFF, q + 8 <= ep + size { localOffset = eb.u64(q); q += 8 }
                        break
                    }
                    ep += size
                }
            }

            // Encrypted entries are refused outright.
            if flags & 0x0001 != 0 || flags & 0x0040 != 0 {
                throw ZipError.invalid("ZIP 已加密，暂不支持加密压缩包")
            }
            if diskStart != 0 {
                throw ZipError.invalid("不支持分卷 ZIP 压缩包")
            }

            let hostOS = UInt8(madeBy >> 8)
            let mode = UInt16((extAttr >> 16) & 0xFFFF)
            let fileType = mode & 0xF000
            if hostOS == 3 && fileType == 0xA000 {
                throw ZipError.invalid("ZIP 包含符号链接条目（\(ZipArchive.displayName(entryName))），已拒绝")
            }
            if hostOS == 3 && fileType != 0 && fileType != 0x8000 && fileType != 0x4000 {
                throw ZipError.invalid("ZIP 包含特殊文件条目（\(ZipArchive.displayName(entryName))），已拒绝")
            }
            let isDirectory = entryName.hasSuffix("/")
                || (hostOS == 3 && fileType == 0x4000)
                || (hostOS != 3 && (extAttr & 0x10) != 0)

            let normalized = try ZipArchive.normalize(entryName, isDirectory: isDirectory)
            if isDirectory { continue }

            guard method == 0 || method == 8 else {
                throw ZipError.invalid("不支持的压缩方式（\(method)，条目 \(normalized)）")
            }
            guard uncompSize <= ZipArchive.maxEntryUncompressed else {
                throw ZipError.invalid("条目过大（\(normalized)），超过 \(ZipArchive.maxEntryUncompressed / 1024 / 1024) MB 上限")
            }
            if method == 0 && compSize != uncompSize {
                throw ZipError.invalid("条目大小不一致（\(normalized)）")
            }
            if method == 8 && uncompSize > 0 && compSize == 0 {
                throw ZipError.invalid("条目压缩数据缺失（\(normalized)）")
            }
            if method == 8 && compSize > UInt64(UInt32.max) {
                throw ZipError.invalid("条目压缩数据过大（\(normalized)）")
            }
            if uncompSize > ZipArchive.maxRatioCheckSize && compSize > 0 && uncompSize / compSize > UInt64(ZipArchive.maxRatio) {
                throw ZipError.invalid("压缩比异常（\(normalized)），疑似压缩炸弹，已拒绝")
            }

            let dedupeKey = normalized.lowercased()
            if seenPaths.contains(dedupeKey) {
                throw ZipError.invalid("ZIP 包含重复条目（\(normalized)），已拒绝")
            }
            seenPaths.insert(dedupeKey)

            guard files.count < ZipArchive.maxFiles else {
                throw ZipError.invalid("ZIP 内文件过多（超过 \(ZipArchive.maxFiles) 个），已拒绝")
            }
            let (newTotal, totalOverflow) = totalUncompressed.addingReportingOverflow(uncompSize)
            guard !totalOverflow, newTotal <= ZipArchive.maxTotalUncompressed else {
                throw ZipError.invalid("ZIP 解压后总大小超过安全上限（4 GB），已拒绝")
            }
            totalUncompressed = newTotal

            // Validate the local header exists and lies inside the archive.
            guard localOffset + 30 <= UInt64(raw.count) else {
                throw ZipError.invalid("条目本地头越界（\(normalized)）")
            }
            let lho = Int(localOffset)
            guard v.u32(lho) == 0x04034b50 else {
                throw ZipError.invalid("条目本地头损坏（\(normalized)）")
            }
            let localNameLen = Int(v.u16(lho + 26))
            let localExtraLen = Int(v.u16(lho + 28))
            let dataStart = localOffset + 30 + UInt64(localNameLen) + UInt64(localExtraLen)
            let (dataEnd, dataOverflow) = dataStart.addingReportingOverflow(compSize)
            guard !dataOverflow, dataEnd <= UInt64(raw.count) else {
                throw ZipError.invalid("条目压缩数据越界（\(normalized)）")
            }

            let ns = normalized as NSString
            let index = files.count
            files.append(ZipEntry(
                index: index,
                path: normalized,
                name: ns.lastPathComponent,
                directory: ns.deletingLastPathComponent,
                size: uncompSize,
                compressedSize: compSize,
                crc32: crc,
                method: method,
                localHeaderOffset: localOffset
            ))
        }

        self.entries = files
    }

    // MARK: - Parsing helpers

    private static func findEOCD(view: ByteView, count: Int) -> Int? {
        let lowest = max(0, count - 22 - 65535)
        var i = count - 22
        while i >= lowest {
            if view.u32(i) == 0x06054b50 {
                let commentLength = Int(view.u16(i + 20))
                if i + 22 + commentLength <= count {
                    return i
                }
            }
            i -= 1
        }
        return nil
    }

    private static func displayName(_ raw: String) -> String {
        let cleaned = raw.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        return cleaned.count > 80 ? String(cleaned.prefix(80)) + "…" : cleaned
    }

    /// Validates an entry name and returns a normalized relative path.
    /// Rejects absolute paths, drive letters, "..", empty components, control characters.
    static func normalize(_ raw: String, isDirectory: Bool) throws -> String {
        if raw.unicodeScalars.contains(where: { $0.value == 0 }) {
            throw ZipError.invalid("ZIP 条目名包含非法字符")
        }
        let unified = raw.replacingOccurrences(of: "\\", with: "/")
        let safeShown = displayName(raw)
        if unified.hasPrefix("/") {
            throw ZipError.invalid("ZIP 包含绝对路径条目（\(safeShown)），已拒绝")
        }
        var parts = unified.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if isDirectory, let last = parts.last, last.isEmpty {
            parts.removeLast()
        }
        guard !parts.isEmpty else {
            throw ZipError.invalid("ZIP 包含空路径条目，已拒绝")
        }
        var result: [String] = []
        for (i, part) in parts.enumerated() {
            if part.isEmpty {
                throw ZipError.invalid("ZIP 包含不安全的路径条目（\(safeShown)），已拒绝")
            }
            if part == ".." {
                throw ZipError.invalid("ZIP 包含路径穿越条目（\(safeShown)），已拒绝")
            }
            if part == "." {
                throw ZipError.invalid("ZIP 包含不安全的路径条目（\(safeShown)），已拒绝")
            }
            if part.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) {
                throw ZipError.invalid("ZIP 条目名包含控制字符，已拒绝")
            }
            if part.utf8.count > 200 {
                throw ZipError.invalid("ZIP 条目名过长，已拒绝")
            }
            if i == 0 && (part.contains(":") || part.hasPrefix("~")) {
                throw ZipError.invalid("ZIP 包含不安全的路径条目（\(safeShown)），已拒绝")
            }
            result.append(part)
        }
        if result.count > 24 {
            throw ZipError.invalid("ZIP 目录层级过深，已拒绝")
        }
        let normalized = result.joined(separator: "/")
        if normalized.utf8.count > 900 {
            throw ZipError.invalid("ZIP 条目路径过长，已拒绝")
        }
        return normalized
    }

    // MARK: - Extraction

    /// Extracts one entry into `directory` (cache dir owned by the app) and verifies CRC-32.
    /// Files are written via a temp file + rename so partially written data is never exposed.
    @discardableResult
    func extract(entry: ZipEntry, to directory: URL) throws -> (url: URL, bytes: UInt64) {
        let fm = FileManager.default
        let rootPath = directory.standardizedFileURL.path
        let dest = directory.appendingPathComponent(entry.path)
        let destPath = dest.standardizedFileURL.path
        guard destPath.hasPrefix(rootPath + "/") else {
            throw ZipError.invalid("目标路径越界，已拒绝写出（\(entry.path)）")
        }
        let destDir = dest.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: destDir, withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
        } catch {
            throw ZipError.invalid("无法创建缓存目录：\(error.localizedDescription)")
        }

        let lho = Int(entry.localHeaderOffset)
        let nameLen = Int(view.u16(lho + 26))
        let extraLen = Int(view.u16(lho + 28))
        let dataStart = lho + 30 + nameLen + extraLen
        let dataEnd = dataStart + Int(entry.compressedSize)
        guard dataStart >= 0, dataEnd >= dataStart, dataEnd <= data.count else {
            throw ZipError.invalid("压缩数据越界（\(entry.path)）")
        }

        let tmp = destDir.appendingPathComponent(".df-\(UUID().uuidString).tmp")
        guard fm.createFile(atPath: tmp.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              let fh = try? FileHandle(forWritingTo: tmp) else {
            throw ZipError.invalid("无法写入缓存文件（\(entry.path)）")
        }

        var closed = false
        func closeHandle() {
            if !closed { try? fh.close(); closed = true }
        }
        func cleanup() {
            closeHandle()
            try? fm.removeItem(at: tmp)
        }

        var crc: uLong = zlib.crc32(0, nil, 0)
        var produced: UInt64 = 0

        do {
            if entry.method == 0 {
                guard entry.compressedSize == entry.size else {
                    throw ZipError.invalid("条目大小不一致（\(entry.path)）")
                }
                let slice = data.subdata(in: dataStart..<dataEnd)
                slice.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
                    if let base = buf.bindMemory(to: Bytef.self).baseAddress, buf.count > 0 {
                        crc = zlib.crc32(crc, base, uInt(buf.count))
                    }
                }
                if !slice.isEmpty {
                    try fh.write(contentsOf: slice)
                }
                produced = entry.size
            } else {
                let outcome = inflateEntry(entry: entry, dataStart: dataStart, handle: fh, crc: &crc, produced: &produced)
                if let failure = outcome { throw ZipError.invalid(failure) }
            }
            closeHandle()

            guard produced == entry.size else {
                cleanup()
                throw ZipError.invalid("解压大小不符（\(entry.path)：期望 \(entry.size)，实际 \(produced)）")
            }
            guard UInt32(truncatingIfNeeded: crc) == entry.crc32 else {
                cleanup()
                throw ZipError.invalid("数据校验失败（CRC 不匹配：\(entry.path)）")
            }
            try? fm.removeItem(at: dest)
            do {
                try fm.moveItem(at: tmp, to: dest)
            } catch {
                cleanup()
                throw ZipError.invalid("无法写入缓存文件：\(error.localizedDescription)")
            }
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dest.path)
            return (dest, produced)
        } catch {
            cleanup()
            throw error
        }
    }

    private func inflateEntry(entry: ZipEntry, dataStart: Int, handle: FileHandle,
                              crc: inout uLong, produced: inout UInt64) -> String? {
        var strm = z_stream()
        var failure: String?
        var finished = false

        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else {
                failure = "压缩数据不可读"
                return
            }
            strm.next_in = UnsafeMutablePointer(mutating: base + dataStart)
            strm.avail_in = uInt(entry.compressedSize)
            let initRC = inflateInit2_(&strm, -15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
            guard initRC == Z_OK else {
                failure = "解压初始化失败（zlib \(initRC)）"
                return
            }
            defer { inflateEnd(&strm) }

            var outBuf = [UInt8](repeating: 0, count: 131072)
            while true {
                var producedNow = 0
                var rc: Int32 = Z_OK
                outBuf.withUnsafeMutableBufferPointer { ob in
                    strm.next_out = ob.baseAddress
                    strm.avail_out = uInt(ob.count)
                    rc = inflate(&strm, Z_NO_FLUSH)
                    producedNow = ob.count - Int(strm.avail_out)
                }
                if producedNow > 0 {
                    produced += UInt64(producedNow)
                    if produced > entry.size {
                        failure = "解压数据超出声明大小（\(entry.path)）"
                        return
                    }
                    outBuf.withUnsafeBytes { (ob: UnsafeRawBufferPointer) in
                        if let p = ob.bindMemory(to: Bytef.self).baseAddress {
                            crc = zlib.crc32(crc, p, uInt(producedNow))
                        }
                    }
                    do {
                        try handle.write(contentsOf: Data(outBuf[0..<producedNow]))
                    } catch {
                        failure = "写入缓存失败（\(entry.path)）"
                        return
                    }
                }
                if rc == Z_STREAM_END {
                    finished = true
                    return
                }
                if rc != Z_OK {
                    failure = "压缩数据损坏（\(entry.path)，zlib 错误 \(rc)）"
                    return
                }
                if producedNow == 0 && strm.avail_in == 0 {
                    failure = "压缩数据不完整（\(entry.path)）"
                    return
                }
            }
        }
        if let failure { return failure }
        return finished ? nil : "压缩数据不完整（\(entry.path)）"
    }
}

/// Bounds-checked little-endian reads over the mapped archive data.
/// Out-of-range reads return 0; callers validate their ranges first.
private struct ByteView {
    let data: Data

    func u16(_ offset: Int) -> UInt16 {
        guard offset >= 0, offset + 2 <= data.count else { return 0 }
        return data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt16.self) }.littleEndian
    }

    func u32(_ offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= data.count else { return 0 }
        return data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }.littleEndian
    }

    func u64(_ offset: Int) -> UInt64 {
        guard offset >= 0, offset + 8 <= data.count else { return 0 }
        return data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self) }.littleEndian
    }
}
