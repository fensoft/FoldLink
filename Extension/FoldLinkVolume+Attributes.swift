import Foundation
import Darwin
import FSKit

extension FoldLinkVolume {
    func attributes(of item: FSNode) throws -> FSItem.Attributes {
        let info = try item.info(), result = FSItem.Attributes()
        result.type = item.type; result.mode = UInt32(info.st_mode & 0o7777)
        result.uid = info.st_uid; result.gid = info.st_gid; result.flags = info.st_flags
        result.size = UInt64(max(0, info.st_size)); result.allocSize = UInt64(max(0, info.st_blocks)) * 512
        result.linkCount = UInt32(info.st_nlink)
        result.fileID = item === rootItem ? .rootDirectory : FSItem.Identifier(rawValue: info.st_ino) ?? .invalid
        result.parentID = item === rootItem ? .parentOfRoot : item.parent === rootItem ? .rootDirectory : FSItem.Identifier(rawValue: item.parent?.key.inode ?? 0) ?? .invalid
        result.accessTime = info.st_atimespec; result.modifyTime = info.st_mtimespec
        result.changeTime = info.st_ctimespec; result.birthTime = info.st_birthtimespec
        return result
    }
    func getAttributes(_ desiredAttributes: FSItem.GetAttributesRequest, of item: FSItem, replyHandler: @escaping (FSItem.Attributes?, Error?) -> Void) {
        value(replyHandler) { try attributes(of: node(item)) }
    }
    func apply(_ request: FSItem.SetAttributesRequest, to item: FSNode, creating: Bool = false) throws {
        try requireWritable()
        // Never acknowledge fields we cannot apply.
        if request.isValid(.type) && (!creating || request.type != item.type) { throw POSIXError(.EINVAL) }
        let unsupported: [FSItem.Attribute] = [.linkCount, .allocSize, .fileID, .parentID, .changeTime, .backupTime, .addedTime]
        if unsupported.contains(where: { request.isValid($0) }) { throw POSIXError(.ENOTSUP) }
        if request.isValid(.mode), request.mode & ~UInt32(0o7777) != 0 { throw POSIXError(.EINVAL) }
        if request.isValid(.size) {
            guard request.size <= UInt64(Int64.max) else { throw POSIXError(.EFBIG) }
            let fd = try item.ioDescriptor(write: true)
            _ = try checked { ftruncate(fd, off_t(request.size)) }
        }
        if request.isValid(.mode) { _ = try checked { fchmod(item.descriptor, mode_t(request.mode)) } }
        if request.isValid(.accessTime) || request.isValid(.modifyTime) {
            let old = try item.info()
            var times = [request.isValid(.accessTime) ? request.accessTime : old.st_atimespec, request.isValid(.modifyTime) ? request.modifyTime : old.st_mtimespec]
            _ = try times.withUnsafeMutableBufferPointer { ptr in try checked { futimens(item.descriptor, ptr.baseAddress) } }
        }
        if request.isValid(.birthTime) {
            var list = attrlist(); list.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT); list.commonattr = UInt32(ATTR_CMN_CRTIME)
            var time = request.birthTime
            _ = try checked { fsetattrlist(item.descriptor, &list, &time, MemoryLayout<timespec>.size, 0) }
        }
        if request.isValid(.flags) { _ = try checked { fchflags(item.descriptor, request.flags) } }
        if request.isValid(.uid) || request.isValid(.gid) {
            _ = try checked { fchown(item.descriptor, request.isValid(.uid) ? request.uid : uid_t.max, request.isValid(.gid) ? request.gid : gid_t.max) }
        }
    }
    func setAttributes(_ newAttributes: FSItem.SetAttributesRequest, on item: FSItem, replyHandler: @escaping (FSItem.Attributes?, Error?) -> Void) {
        value(replyHandler) { let item = try node(item); try apply(newAttributes, to: item); return try attributes(of: item) }
    }
    func getXattr(named name: FSFileName, of item: FSItem, replyHandler: @escaping (Data?, Error?) -> Void) {
        value(replyHandler) {
            let item = try node(item)
            return try name.withPOSIXName(component: false) { key in
                for _ in 0..<3 {
                    let count = try checked { fgetxattr(item.descriptor, key, nil, 0, 0, 0) }
                    var data = Data(count: count)
                    let read = data.withUnsafeMutableBytes { fgetxattr(item.descriptor, key, $0.baseAddress, $0.count, 0, 0) }
                    if read >= 0 { return Data(data.prefix(read)) }
                    if errno != ERANGE { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                }
                throw POSIXError(.ERANGE)
            }
        }
    }
    func setXattr(named name: FSFileName, to value: Data?, on item: FSItem, policy: FSVolume.SetXattrPolicy, replyHandler: @escaping (Error?) -> Void) {
        perform(replyHandler) {
            try requireWritable(); let item = try node(item)
            try name.withPOSIXName(component: false) { key in
                if policy == .delete { _ = try checked { fremovexattr(item.descriptor, key, 0) }; return }
                guard let value else { throw POSIXError(.EINVAL) }
                let flags: Int32
                switch policy {
                case .alwaysSet: flags = 0
                case .mustCreate: flags = XATTR_CREATE
                case .mustReplace: flags = XATTR_REPLACE
                default: throw POSIXError(.EINVAL)
                }
                _ = try value.withUnsafeBytes { bytes in try checked { fsetxattr(item.descriptor, key, bytes.baseAddress, bytes.count, 0, flags) } }
            }
        }
    }
    func listXattrs(of item: FSItem, replyHandler: @escaping ([FSFileName]?, Error?) -> Void) {
        value(replyHandler) {
            let item = try node(item)
            for _ in 0..<3 {
                let count = try checked { flistxattr(item.descriptor, nil, 0, 0) }
                var bytes = [CChar](repeating: 0, count: count)
                let read = bytes.withUnsafeMutableBufferPointer { flistxattr(item.descriptor, $0.baseAddress, $0.count, 0) }
                if read >= 0 { return Data(bytes.map { UInt8(bitPattern: $0) }.prefix(read)).split(separator: 0).map { FSFileName(data: Data($0)) } }
                if errno != ERANGE { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            }
            throw POSIXError(.ERANGE)
        }
    }
}
