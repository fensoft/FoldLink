import Foundation
import Darwin

public enum SystemMounts {
    static func record(from entry: statfs) -> MountRecord {
        var entry = entry
        func string<T>(_ value: inout T) -> String {
            withUnsafePointer(to: &value) { pointer in pointer.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<T>.size) { String(cString: $0) } }
        }
        let type = string(&entry.f_fstypename)
        var source = string(&entry.f_mntfromname)
        if type == FoldLinkInfo.fileSystemType, let url = URL(string: source), url.isFileURL,
           url.host == nil || url.host == "" || url.host == "localhost" {
            source = url.path
        }
        return MountRecord(source: source, target: string(&entry.f_mntonname), readOnly: entry.f_flags & UInt32(MNT_RDONLY) != 0, fileSystemType: type)
    }
    public static func all() throws -> [MountRecord] {
        // Retry if the table grows between sizing and filling it.
        for _ in 0..<4 {
            let count = getfsstat(nil, 0, MNT_NOWAIT)
            guard count >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            var entries: [statfs] = .init(repeating: statfs(), count: Int(count) + 16)
            let capacity = entries.count
            let filled = entries.withUnsafeMutableBufferPointer { getfsstat($0.baseAddress, Int32($0.count * MemoryLayout<statfs>.stride), MNT_NOWAIT) }
            guard filled >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            if Int(filled) >= capacity { continue }
            return entries.prefix(Int(filled)).map { record(from: $0) }
        }
        throw FoldLinkError("Mount table kept changing; retry the operation.")
    }
}
