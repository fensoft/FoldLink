import Foundation
import Darwin
import FSKit

func checked<T: SignedInteger>(_ operation: () -> T) throws -> T {
    let result = operation()
    if result < 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    return result
}

extension FSFileName {
    func withPOSIXName<T>(component: Bool = true, _ body: (UnsafePointer<CChar>) throws -> T) throws -> T {
        let bytes = data
        guard !bytes.isEmpty, !bytes.contains(0), !component || (!bytes.contains(47) && bytes != Data(".".utf8) && bytes != Data("..".utf8)) else { throw POSIXError(.EINVAL) }
        return try (bytes + Data([0])).withUnsafeBytes { try body($0.baseAddress!.assumingMemoryBound(to: CChar.self)) }
    }
}

struct NodeID: Hashable { let device: dev_t; let inode: ino_t }

final class FSNode: FSItem {
    let descriptor: Int32
    let key: NodeID
    let type: FSItem.ItemType
    var parent: FSNode?
    var name: FSFileName
    private var readFD: Int32 = -1
    private var writeFD: Int32 = -1
    private var closed = false

    init(descriptor: Int32, name: FSFileName, parent: FSNode?) throws {
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { let code = errno; Darwin.close(descriptor); throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
        self.descriptor = descriptor; self.key = NodeID(device: info.st_dev, inode: info.st_ino)
        self.name = name; self.parent = parent
        switch info.st_mode & S_IFMT {
        case S_IFDIR: type = .directory
        case S_IFREG: type = .file
        case S_IFLNK: type = .symlink
        case S_IFIFO: type = .fifo
        case S_IFSOCK: type = .socket
        case S_IFCHR: type = .charDevice
        case S_IFBLK: type = .blockDevice
        default: type = .unknown
        }
        super.init()
    }
    deinit { closeAll() }
    func info() throws -> stat {
        guard !closed else { throw POSIXError(.ESTALE) }
        var result = stat(); _ = try checked { fstat(descriptor, &result) }; return result
    }
    // Transfer the writable open returned by O_CREAT before applying the final
    // mode (Git creates writable descriptors for files whose mode is 0444).
    // It must survive until the corresponding close, just like a native open.
    func retainCreationWriteDescriptor(_ fd: Int32) throws {
        guard !closed, type == .file, writeFD < 0 else { throw POSIXError(.EINVAL) }
        var info = stat(); _ = try checked { fstat(fd, &info) }
        guard info.st_dev == key.device, info.st_ino == key.inode else { throw POSIXError(.ESTALE) }
        writeFD = fd
    }
    func ioDescriptor(write: Bool) throws -> Int32 {
        guard !closed else { throw POSIXError(.ESTALE) }
        guard type == .file else { throw POSIXError(type == .directory ? .EISDIR : .ENOTSUP) }
        if write && writeFD >= 0 { return writeFD }
        if !write && readFD >= 0 { return readFD }
        guard let parent else { throw POSIXError(.EINVAL) }
        let fd = try name.withPOSIXName { name in try checked { openat(parent.descriptor, name, (write ? O_WRONLY : O_RDONLY) | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK) } }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_ino == key.inode, info.st_dev == key.device else {
            Darwin.close(fd); throw POSIXError(.ESTALE)
        }
        if write { writeFD = fd } else { readFD = fd }
        return fd
    }
    func synchronize() throws {
        if writeFD >= 0 { _ = try checked { fsync(writeFD) } }
    }
    func closeIO(keeping modes: FSVolume.OpenModes = []) throws {
        if !modes.contains(.write), writeFD >= 0 {
            try synchronize()
            let fd = writeFD; writeFD = -1; _ = try checked { Darwin.close(fd) }
        }
        if !modes.contains(.read), readFD >= 0 { let fd = readFD; readFD = -1; _ = try checked { Darwin.close(fd) } }
    }
    func closeAll() {
        guard !closed else { return }; closed = true
        if readFD >= 0 { Darwin.close(readFD); readFD = -1 }
        if writeFD >= 0 { Darwin.close(writeFD); writeFD = -1 }
        Darwin.close(descriptor)
    }
}
