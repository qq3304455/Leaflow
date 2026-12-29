import Foundation

/// ZIP 工具类：创建（NSFileCoordinator）和解压（手动解析 + zlib）
nonisolated enum ZipUtility {
    enum ZipError: LocalizedError, Sendable {
        case invalidArchive
        case unsupportedCompression(UInt16)
        case decompressionFailed
        case coordinatorFailed(NSError)
        
        var errorDescription: String? {
            switch self {
            case .invalidArchive: return "无效的 ZIP 文件"
            case .unsupportedCompression(let m): return "不支持的压缩方式: \(m)"
            case .decompressionFailed: return "解压失败"
            case .coordinatorFailed(let e): return "创建 ZIP 失败: \(e.localizedDescription)"
            }
        }
    }
    
    // MARK: - 创建 ZIP（NSFileCoordinator）
    
    static func createZip(from directory: URL, to destination: URL) throws {
        var coordinatorError: NSError?
        var innerError: Error?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: directory, options: .forUploading, error: &coordinatorError) { tempZipURL in
            do {
                let fm = FileManager.default
                if fm.fileExists(atPath: destination.path) {
                    try fm.removeItem(at: destination)
                }
                try fm.copyItem(at: tempZipURL, to: destination)
            } catch {
                innerError = error
            }
        }
        if let error = coordinatorError { throw ZipError.coordinatorFailed(error) }
        if let error = innerError { throw error }
    }
    
    private static let maxTotalUncompressedBytes: Int64 = 512 * 1024 * 1024

    // MARK: - 解压 ZIP
    
    static func extractZip(from zipURL: URL, to directory: URL) throws {
        let data = try Data(contentsOf: zipURL)
        let fm = FileManager.default
        
        guard let eocd = findEOCD(in: data) else {
            throw ZipError.invalidArchive
        }
        
        let cdOffset = Int(eocd.centralDirectoryOffset)
        let cdEntryCount = Int(eocd.totalEntries)
        
        var entries: [CentralDirectoryEntry] = []
        var offset = cdOffset
        for _ in 0..<cdEntryCount {
            guard let entry = parseCentralDirectoryEntry(data: data, offset: offset) else {
                throw ZipError.invalidArchive
            }
            entries.append(entry)
            offset = entry.nextOffset
        }
        
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let rootDir = directory.resolvingSymlinksInPath().standardizedFileURL
        let rootPrefix = rootDir.path.hasSuffix("/") ? rootDir.path : rootDir.path + "/"
        var totalWrittenBytes: Int64 = 0
        
        for entry in entries {
            let trimmedName = entry.fileName.trimmingCharacters(in: CharacterSet(charactersIn: "/\\"))
            guard !trimmedName.isEmpty else { continue }
            // 安全检查：防止路径遍历攻击与同名兄弟目录前缀绕过
            let components = trimmedName
                .replacingOccurrences(of: "\\", with: "/")
                .split(separator: "/")
                .map(String.init)
                .filter { !$0.isEmpty && $0 != "." }
            guard !components.isEmpty, !components.contains("..") else { continue }

            var destURL = rootDir
            for comp in components {
                destURL.appendPathComponent(comp)
            }
            destURL = destURL.standardizedFileURL
            guard destURL.path.hasPrefix(rootPrefix), destURL.path != rootDir.path else { continue }
            
            if entry.fileName.hasSuffix("/") || entry.fileName.hasSuffix("\\") {
                try fm.createDirectory(at: destURL, withIntermediateDirectories: true)
                continue
            }
            
            try fm.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            
            guard let localHeader = parseLocalFileHeader(data: data, offset: Int(entry.localHeaderOffset)) else {
                throw ZipError.invalidArchive
            }
            
            let fileData: Data
            switch entry.compressionMethod {
            case 0: // Stored
                let start = localHeader.dataOffset
                let end = start + Int(entry.compressedSize)
                guard end <= data.count else { throw ZipError.invalidArchive }
                fileData = data[start..<end]
                
            case 8: // Deflate
                let start = localHeader.dataOffset
                let end = start + Int(entry.compressedSize)
                guard end <= data.count else { throw ZipError.invalidArchive }
                let compressed = Data(data[start..<end])
                guard let decompressed = inflateRawDeflate(compressed, expectedSize: Int(entry.uncompressedSize)) else {
                    throw ZipError.decompressionFailed
                }
                fileData = decompressed
                
            default:
                throw ZipError.unsupportedCompression(entry.compressionMethod)
            }
            
            totalWrittenBytes += Int64(fileData.count)
            guard totalWrittenBytes <= maxTotalUncompressedBytes else {
                throw ZipError.decompressionFailed
            }
            try fileData.write(to: destURL)
        }
    }
    
    // MARK: - ZIP 格式解析
    
    private struct EOCDRecord {
        let totalEntries: UInt16
        let centralDirectorySize: UInt32
        let centralDirectoryOffset: UInt32
    }
    
    private struct CentralDirectoryEntry {
        let compressionMethod: UInt16
        let compressedSize: UInt32
        let uncompressedSize: UInt32
        let fileName: String
        let localHeaderOffset: UInt32
        let nextOffset: Int
    }
    
    private struct LocalFileHeader {
        let dataOffset: Int
    }
    
    private static func findEOCD(in data: Data) -> EOCDRecord? {
        // EOCD 签名: 0x06054b50 (little-endian: 50 4b 05 06)
        let minPos = max(0, data.count - 65557)
        for i in stride(from: data.count - 22, through: minPos, by: -1) {
            guard i >= 0 else { break }
            if data[i] == 0x50 && data[i+1] == 0x4b && data[i+2] == 0x05 && data[i+3] == 0x06 {
                return EOCDRecord(
                    totalEntries: readUInt16(data, at: i + 10),
                    centralDirectorySize: readUInt32(data, at: i + 12),
                    centralDirectoryOffset: readUInt32(data, at: i + 16)
                )
            }
        }
        return nil
    }
    
    private static func parseCentralDirectoryEntry(data: Data, offset: Int) -> CentralDirectoryEntry? {
        guard offset + 46 <= data.count else { return nil }
        // 签名: 0x02014b50
        guard data[offset] == 0x50, data[offset+1] == 0x4b,
              data[offset+2] == 0x01, data[offset+3] == 0x02 else { return nil }
        
        let compressionMethod = readUInt16(data, at: offset + 10)
        let compressedSize = readUInt32(data, at: offset + 20)
        let uncompressedSize = readUInt32(data, at: offset + 24)
        let fileNameLength = Int(readUInt16(data, at: offset + 28))
        let extraFieldLength = Int(readUInt16(data, at: offset + 30))
        let fileCommentLength = Int(readUInt16(data, at: offset + 32))
        let localHeaderOffset = readUInt32(data, at: offset + 42)
        
        let fileNameStart = offset + 46
        let fileNameEnd = fileNameStart + fileNameLength
        guard fileNameEnd <= data.count else { return nil }
        let nameSlice = data[fileNameStart..<fileNameEnd]
        let fileName: String
        if let utf8Name = String(data: nameSlice, encoding: .utf8) {
            fileName = utf8Name
        } else {
            let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
            fileName = String(data: nameSlice, encoding: gb18030) ?? ""
        }
        
        return CentralDirectoryEntry(
            compressionMethod: compressionMethod,
            compressedSize: compressedSize,
            uncompressedSize: uncompressedSize,
            fileName: fileName,
            localHeaderOffset: localHeaderOffset,
            nextOffset: fileNameEnd + extraFieldLength + fileCommentLength
        )
    }
    
    private static func parseLocalFileHeader(data: Data, offset: Int) -> LocalFileHeader? {
        guard offset + 30 <= data.count else { return nil }
        // 签名: 0x04034b50
        guard data[offset] == 0x50, data[offset+1] == 0x4b,
              data[offset+2] == 0x03, data[offset+3] == 0x04 else { return nil }
        
        let fileNameLength = Int(readUInt16(data, at: offset + 26))
        let extraFieldLength = Int(readUInt16(data, at: offset + 28))
        
        return LocalFileHeader(dataOffset: offset + 30 + fileNameLength + extraFieldLength)
    }
    
    // MARK: - Raw Deflate 解压（使用 Compression framework）
    
    private static func inflateRawDeflate(_ data: Data, expectedSize: Int) -> Data? {
        if data.isEmpty && expectedSize == 0 {
            return Data()
        }
        // Apple Compression framework 的 .zlib 原生即为 RFC 1951 Raw Deflate，直接解压避免无效异常开销
        if let decompressed = try? (data as NSData).decompressed(using: .zlib) as Data {
            return decompressed
        }
        // 兼容极少数带 2 字节 RFC 1950 zlib 头与 4 字节尾的非标条目
        if data.count > 6 {
            let stripped = Data(data.dropFirst(2).dropLast(4))
            if let decompressed = try? (stripped as NSData).decompressed(using: .zlib) as Data {
                return decompressed
            }
        }
        return nil
    }
    
    // MARK: - 字节读取
    
    private static func readUInt16(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }
    
    private static func readUInt32(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset]) |
        (UInt32(data[offset + 1]) << 8) |
        (UInt32(data[offset + 2]) << 16) |
        (UInt32(data[offset + 3]) << 24)
    }
}
