import Foundation

/// The `.blockwriter` package: a directory containing `document.json`.
/// Other entries (e.g. a future `assets/`) are preserved on save.
public enum DocumentPackage {
    public static let fileExtension = "blockwriter"
    /// Extension of documents saved before the rename; still readable.
    public static let legacyFileExtension = "writing"
    public static let documentFileName = "document.json"

    public static func read(_ wrapper: FileWrapper) throws -> DecodedDocument {
        guard wrapper.isDirectory,
              let json = wrapper.fileWrappers?[documentFileName],
              let data = json.regularFileContents
        else { throw DocumentCodingError.missingDocumentJSON }
        return try DocumentCoding.decode(data)
    }

    /// Builds the package. If `previous` is given (the wrapper from the last
    /// save), entries other than `document.json` are carried over.
    public static func makeFileWrapper(_ document: WritingDocument, previous: FileWrapper? = nil) throws -> FileWrapper {
        let data = try DocumentCoding.encode(document)
        var children: [String: FileWrapper] = [:]
        if let previous, previous.isDirectory, let existing = previous.fileWrappers {
            for (name, child) in existing where name != documentFileName {
                children[name] = child
            }
        }
        let json = FileWrapper(regularFileWithContents: data)
        json.preferredFilename = documentFileName
        children[documentFileName] = json
        return FileWrapper(directoryWithFileWrappers: children)
    }
}
