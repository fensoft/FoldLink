/* Parts of the FSKit protocol structure and backing-volume queries are adapted
 from Apple's Building a passthrough file system sample. See LICENSE.txt. */
import Foundation
import Darwin
import FSKit
import OSLog

final class FoldLinkVolume: FSVolume, FSVolume.Operations, FSVolume.ReadWriteOperations, FSVolume.OpenCloseOperations, FSVolume.XattrOperations, FSVolume.PreallocateOperations {
    let rootItem: FSNode
    private(set) var readOnly: Bool
    var cache: [NodeID: FSNode] = [:]
    let lock = NSRecursiveLock()
    init(rootPath: String, readOnly: Bool) throws {
        let fd = try checked { Darwin.open(rootPath, O_RDONLY | O_DIRECTORY | O_CLOEXEC) }
        rootItem = try FSNode(descriptor: fd, name: FSFileName(string: "."), parent: nil)
        self.readOnly = readOnly
        super.init(volumeID: .init(uuid: UUID()), volumeName: FSFileName(string: URL(fileURLWithPath: rootPath).lastPathComponent))
        cache[rootItem.key] = rootItem
    }
    func requireWritable() throws { if readOnly { throw POSIXError(.EROFS) } }
    func node(_ item: FSItem) throws -> FSNode {
        guard let result = item as? FSNode else { throw POSIXError(.EINVAL) }
        _ = try result.info(); return result
    }
    func value<T>(_ reply: (T?, Error?) -> Void, _ operation: () throws -> T) {
        lock.lock(); defer { lock.unlock() }
        do { reply(try operation(), nil) } catch { reply(nil, error) }
    }
    func perform(_ reply: (Error?) -> Void, _ operation: () throws -> Void) {
        lock.lock(); defer { lock.unlock() }
        do { try operation(); reply(nil) } catch { reply(error) }
    }
    func find(_ name: FSFileName, in parent: FSNode, retaining: Bool = true) throws -> FSNode {
        guard parent.type == .directory else { throw POSIXError(.ENOTDIR) }
        if name.data == Data(".".utf8) { return parent }
        if name.data == Data("..".utf8) { return parent.parent ?? rootItem }
        let fd = try name.withPOSIXName { path in try checked { openat(parent.descriptor, path, O_EVTONLY | O_SYMLINK | O_CLOEXEC | O_NONBLOCK) } }
        let item = try FSNode(descriptor: fd, name: name, parent: parent)
        if !retaining { return item }
        if let existing = cache[item.key] { existing.name = name; existing.parent = parent; return existing }
        cache[item.key] = item; return item
    }
    func applyActivationOptions(_ options: [String]) throws {
        for option in options.flatMap({ $0.split(separator: ",").map(String.init) }) {
            if option == "rdonly" || option == "ro" { readOnly = true }
            if option.hasPrefix("foldlink_name=") {
                guard let data = Data(base64Encoded: String(option.dropFirst("foldlink_name=".count))),
                      let decoded = String(data: data, encoding: .utf8), !decoded.isEmpty,
                      !decoded.contains("/"), !decoded.contains("\0") else { throw POSIXError(.EINVAL) }
                name = FSFileName(string: decoded)
            }
        }
    }
    func activate(options: FSTaskOptions, replyHandler: @escaping (FSItem?, Error?) -> Void) {
        value(replyHandler) { try applyActivationOptions(options.taskOptions); return rootItem }
    }
    func deactivate(options: FSDeactivateOptions, replyHandler: @escaping (Error?) -> Void) {
        perform(replyHandler) {
            for item in cache.values { try item.synchronize() }
            for item in cache.values { item.closeAll() }
            cache.removeAll()
        }
    }
    func mount(options: FSTaskOptions, replyHandler: @escaping (Error?) -> Void) {
        perform(replyHandler) { try applyActivationOptions(options.taskOptions) }
    }
    func unmount(replyHandler: @escaping () -> Void) { replyHandler() }
    func synchronize(flags: FSSyncFlags, replyHandler: @escaping (Error?) -> Void) {
        perform(replyHandler) { for item in cache.values { try item.synchronize() }; _ = try checked { fsync(rootItem.descriptor) } }
    }
    func lookupItem(named name: FSFileName, inDirectory directory: FSItem, replyHandler: @escaping (FSItem?, FSFileName?, Error?) -> Void) {
        value({ item, error in replyHandler(item, error == nil ? name : nil, error) }) { try find(name, in: node(directory)) }
    }
    func reclaimItem(_ item: FSItem, replyHandler: @escaping (Error?) -> Void) {
        perform(replyHandler) {
            let item = try node(item)
            if item !== rootItem { try item.closeIO(); cache.removeValue(forKey: item.key) }
        }
    }
    func openItem(_ item: FSItem, modes: FSVolume.OpenModes, replyHandler: @escaping (Error?) -> Void) {
        perform(replyHandler) {
            let item = try node(item)
            if modes.contains(.write) { try requireWritable() }
            if item.type == .directory { return }
            guard item.type == .file else { throw POSIXError(.ENOTSUP) }
            if modes.contains(.read) { _ = try item.ioDescriptor(write: false) }
            if modes.contains(.write) { _ = try item.ioDescriptor(write: true) }
        }
    }
    func closeItem(_ item: FSItem, modes: FSVolume.OpenModes, replyHandler: @escaping (Error?) -> Void) {
        perform(replyHandler) { try node(item).closeIO(keeping: modes) }
    }
    func read(from item: FSItem, at offset: off_t, length: Int, into buffer: FSMutableFileDataBuffer, replyHandler: @escaping (Int, Error?) -> Void) {
        value({ count, error in replyHandler(count ?? 0, error) }) {
            guard offset >= 0, length >= 0 else { throw POSIXError(.EINVAL) }
            let fd = try node(item).ioDescriptor(write: false)
            return try buffer.withUnsafeMutableBytes { bytes in
                guard length <= bytes.count else { throw POSIXError(.EINVAL) }
                return try checked { pread(fd, bytes.baseAddress, length, offset) }
            }
        }
    }
    func write(contents: Data, to item: FSItem, at offset: off_t, replyHandler: @escaping (Int, Error?) -> Void) {
        value({ count, error in replyHandler(count ?? 0, error) }) {
            try requireWritable(); guard offset >= 0 else { throw POSIXError(.EINVAL) }
            let fd = try node(item).ioDescriptor(write: true)
            return try contents.withUnsafeBytes { bytes in try checked { pwrite(fd, bytes.baseAddress, bytes.count, offset) } }
        }
    }
    var maximumLinkCount: Int { max(1, Int(fpathconf(rootItem.descriptor, _PC_LINK_MAX))) }
    func preallocateSpace(for item: FSItem, at offset: off_t, length: Int, flags: FSVolume.PreallocateFlags, replyHandler: @escaping (Int, Error?) -> Void) {
        value({ count, error in replyHandler(count ?? 0, error) }) {
            try requireWritable()
            let supported: FSVolume.PreallocateFlags = [.contiguous, .all, .persist, .fromEOF]
            guard length >= 0, flags.subtracting(supported).isEmpty else { throw POSIXError(.EINVAL) }
            // FSKit currently requests allocation from physical EOF. Darwin's
            // alternative mode uses a volume address, not a logical file offset.
            guard flags.contains(.fromEOF) else { throw POSIXError(.ENOTSUP) }
            let fd = try node(item).ioDescriptor(write: true)
            var store = fstore_t()
            if flags.contains(.contiguous) { store.fst_flags |= UInt32(F_ALLOCATECONTIG) }
            if flags.contains(.all) { store.fst_flags |= UInt32(F_ALLOCATEALL) }
            if flags.contains(.persist) { store.fst_flags |= UInt32(F_ALLOCATEPERSIST) }
            store.fst_posmode = F_PEOFPOSMODE
            store.fst_offset = 0 // .fromEOF explicitly ignores the supplied offset.
            store.fst_length = off_t(length)
            _ = try checked { fcntl(fd, F_PREALLOCATE, &store) }
            return Int(store.fst_bytesalloc)
        }
    }
    var maximumNameLength: Int { max(1, Int(fpathconf(rootItem.descriptor, _PC_NAME_MAX))) }
    var restrictsOwnershipChanges: Bool { true }
    var truncatesLongNames: Bool { false }
    var maximumFileSizeInBits: Int { 64 }
    var maximumXattrSizeInBits: Int { max(0, Int(fpathconf(rootItem.descriptor, _PC_XATTR_SIZE_BITS))) }
    var volumeStatistics: FSStatFSResult {
        let result = FSStatFSResult(fileSystemTypeName: "foldlink")
        var info = statfs()
        guard fstatfs(rootItem.descriptor, &info) == 0 else { return result }
        result.blockSize = Int(info.f_bsize); result.ioSize = Int(info.f_iosize)
        result.totalBlocks = info.f_blocks; result.availableBlocks = readOnly ? 0 : info.f_bavail
        result.freeBlocks = info.f_bfree; result.usedBlocks = info.f_blocks - info.f_bfree
        result.totalFiles = info.f_files; result.freeFiles = info.f_ffree
        return result
    }
    private func supports(_ capability: Int32) -> Bool {
        var attrs = attrlist(); attrs.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT); attrs.volattr = UInt32(ATTR_VOL_CAPABILITIES)
        let size = MemoryLayout<UInt32>.size + MemoryLayout<vol_capabilities_attr_t>.size
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 4); defer { buffer.deallocate() }
        guard fgetattrlist(rootItem.descriptor, &attrs, buffer, size, 0) == 0 else { return false }
        let caps = buffer.advanced(by: 4).assumingMemoryBound(to: vol_capabilities_attr_t.self).pointee
        return caps.valid.0 & UInt32(capability) != 0 && caps.capabilities.0 & UInt32(capability) != 0
    }
    var supportedVolumeCapabilities: FSVolume.SupportedCapabilities {
        let caps = FSVolume.SupportedCapabilities()
        caps.supportsSymbolicLinks = supports(VOL_CAP_FMT_SYMBOLICLINKS)
        caps.supportsHardLinks = supports(VOL_CAP_FMT_HARDLINKS)
        caps.supportsSparseFiles = supports(VOL_CAP_FMT_SPARSE_FILES)
        caps.supports64BitObjectIDs = true
        caps.caseFormat = supports(VOL_CAP_FMT_CASE_SENSITIVE) ? .sensitive : .insensitiveCasePreserving
        return caps
    }
}
