import Foundation
import Darwin
import FSKit

extension FoldLinkVolume {
    func createItem(named name: FSFileName, type: FSItem.ItemType, inDirectory directory: FSItem, attributes request: FSItem.SetAttributesRequest, replyHandler: @escaping (FSItem?, FSFileName?, Error?) -> Void) {
        value({ item, error in replyHandler(item, error == nil ? name : nil, error) }) {
            try requireWritable(); let directory = try node(directory)
            var creationFD: Int32 = -1
            defer { if creationFD >= 0 { Darwin.close(creationFD) } }
            try name.withPOSIXName { path in
                switch type {
                case .directory: _ = try checked { mkdirat(directory.descriptor, path, 0o700) }
                case .file:
                    creationFD = try checked { openat(directory.descriptor, path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0o600) }
                default: throw POSIXError(.ENOTSUP)
                }
            }
            do {
                let item = try find(name, in: directory, retaining: false)
                if creationFD >= 0 {
                    try item.retainCreationWriteDescriptor(creationFD)
                    creationFD = -1 // FSNode owns it, including on attribute failure.
                }
                try apply(request, to: item, creating: true)
                cache[item.key] = item
                return item
            }
            catch {
                _ = try? name.withPOSIXName { unlinkat(directory.descriptor, $0, type == .directory ? AT_REMOVEDIR : 0) }
                throw error
            }
        }
    }
    func createSymbolicLink(named name: FSFileName, inDirectory directory: FSItem, attributes request: FSItem.SetAttributesRequest, linkContents contents: FSFileName, replyHandler: @escaping (FSItem?, FSFileName?, Error?) -> Void) {
        value({ item, error in replyHandler(item, error == nil ? name : nil, error) }) {
            try requireWritable(); let directory = try node(directory)
            _ = try name.withPOSIXName { path in try contents.withPOSIXName(component: false) { destination in try checked { symlinkat(destination, directory.descriptor, path) } } }
            do {
                let item = try find(name, in: directory, retaining: false)
                try apply(request, to: item, creating: true)
                cache[item.key] = item
                return item
            }
            catch { _ = try? name.withPOSIXName { unlinkat(directory.descriptor, $0, 0) }; throw error }
        }
    }
    func readSymbolicLink(_ item: FSItem, replyHandler: @escaping (FSFileName?, Error?) -> Void) {
        value(replyHandler) {
            let item = try node(item)
            guard item.type == .symlink else { throw POSIXError(.EINVAL) }
            var bytes = [UInt8](repeating: 0, count: 65536)
            let count = try bytes.withUnsafeMutableBytes { ptr in try checked { freadlink(item.descriptor, ptr.baseAddress!.assumingMemoryBound(to: CChar.self), ptr.count) } }
            guard count < bytes.count else { throw POSIXError(.ENAMETOOLONG) }
            return FSFileName(data: Data(bytes.prefix(count)))
        }
    }
    func createLink(to item: FSItem, named name: FSFileName, inDirectory directory: FSItem, replyHandler: @escaping (FSFileName?, Error?) -> Void) {
        value(replyHandler) {
            try requireWritable(); let item = try node(item), destination = try node(directory)
            guard item.type == .file, let parent = item.parent else { throw POSIXError(.EPERM) }
            let source = try find(item.name, in: parent)
            guard source.key == item.key else { throw POSIXError(.ESTALE) }
            _ = try item.name.withPOSIXName { old in try name.withPOSIXName { new in try checked { linkat(parent.descriptor, old, destination.descriptor, new, 0) } } }
            return name
        }
    }
    func removeItem(_ item: FSItem, named name: FSFileName, fromDirectory directory: FSItem, replyHandler: @escaping (Error?) -> Void) {
        perform(replyHandler) {
            try requireWritable(); let item = try node(item), directory = try node(directory)
            let actual = try find(name, in: directory)
            guard actual.key == item.key else { throw POSIXError(.ESTALE) }
            _ = try name.withPOSIXName { path in try checked { unlinkat(directory.descriptor, path, item.type == .directory ? AT_REMOVEDIR : 0) } }
        }
    }
    func renameItem(_ item: FSItem, inDirectory sourceDirectory: FSItem, named sourceName: FSFileName, to destinationName: FSFileName, inDirectory destinationDirectory: FSItem, overItem: FSItem?, replyHandler: @escaping (FSFileName?, Error?) -> Void) {
        value(replyHandler) {
            try requireWritable(); let item = try node(item), source = try node(sourceDirectory), destination = try node(destinationDirectory)
            guard try find(sourceName, in: source).key == item.key else { throw POSIXError(.ESTALE) }
            _ = try sourceName.withPOSIXName { old in try destinationName.withPOSIXName { new in try checked { renameat(source.descriptor, old, destination.descriptor, new) } } }
            item.parent = destination; item.name = destinationName
            return destinationName
        }
    }
    func enumerateDirectory(_ directory: FSItem, startingAt cookie: FSDirectoryCookie, verifier: FSDirectoryVerifier, attributes request: FSItem.GetAttributesRequest?, packer: FSDirectoryEntryPacker, replyHandler: @escaping (FSDirectoryVerifier, Error?) -> Void) {
        lock.lock(); defer { lock.unlock() }
        do {
            let directory = try node(directory)
            let current = try directoryVersion(directory)
            if cookie.rawValue != 0 && verifier.rawValue != 0 && verifier != current { throw invalidCookie }
            try walkDirectory(directory, startingAt: cookie, includeAttributes: request != nil) { name, type, id, cookie, attrs in
                packer.packEntry(name: name, itemType: type, itemID: id, nextCookie: cookie, attributes: attrs)
            }
            guard try directoryVersion(directory) == current else { throw invalidCookie }
            replyHandler(current, nil)
        } catch { replyHandler(FSDirectoryVerifier(0), error) }
    }
    private var invalidCookie: NSError { NSError(domain: NSPOSIXErrorDomain, code: FSError.Code.invalidDirectoryCookie.rawValue) }
    func directoryVersion(_ directory: FSNode) throws -> FSDirectoryVerifier {
        let info = try directory.info()
        var version: UInt64 = 14695981039346656037
        for field in [info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec, info.st_ctimespec.tv_sec, info.st_ctimespec.tv_nsec] {
            version = (version ^ UInt64(bitPattern: Int64(field))) &* 1099511628211
        }
        return FSDirectoryVerifier(version == 0 ? 1 : version)
    }
    func walkDirectory(_ directory: FSNode, startingAt cookie: FSDirectoryCookie, includeAttributes: Bool,
                       pack: (FSFileName, FSItem.ItemType, FSItem.Identifier, FSDirectoryCookie, FSItem.Attributes?) -> Bool) throws {
        lock.lock(); defer { lock.unlock() }
            guard directory.type == .directory else { throw POSIXError(.ENOTDIR) }
            // Open a separate description: fdopendir owns it and must not consume the item's descriptor or enumeration offset.
            let fd = try checked { openat(directory.descriptor, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC) }
            guard let stream = fdopendir(fd) else { let code = errno; Darwin.close(fd); throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
            defer { closedir(stream) }
            // Cookies are entry indices, never telldir tokens from a closed stream.
            var index: UInt64 = 0
            while true {
                errno = 0
                guard let entry = readdir(stream) else {
                    if errno != 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }; break
                }
                let data = withUnsafePointer(to: &entry.pointee.d_name) { Data(bytes: $0, count: Int(entry.pointee.d_namlen)) }
                if includeAttributes && (data == Data(".".utf8) || data == Data("..".utf8)) { continue }
                index += 1
                if index <= cookie.rawValue { continue }
                let name = FSFileName(data: data)
                let item: FSNode
                do { item = try find(name, in: directory, retaining: false) }
                catch let error as POSIXError where error.code == .ENOENT { continue }
                let attrs = includeAttributes ? try attributes(of: item) : nil
                let id: FSItem.Identifier = item === rootItem ? .rootDirectory : FSItem.Identifier(rawValue: item.key.inode) ?? .invalid
                if !pack(name, item.type, id, FSDirectoryCookie(index), attrs) { break }
            }
            if cookie.rawValue > index { throw invalidCookie }
    }
}
