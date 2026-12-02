import FSKit

@main
struct FoldLinkExtension: UnaryFileSystemExtension {
    var fileSystem: FoldLinkFileSystem { FoldLinkFileSystem() }
}
