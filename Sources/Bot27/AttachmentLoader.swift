import AppKit
import UniformTypeIdentifiers

enum AttachmentLoader {
    enum Result {
        case image(String)
        case document(DocumentAttachment)
    }

    private static let queue = DispatchQueue(label: "Bot27.attachments", qos: .userInitiated)

    static func load(_ url: URL) async throws -> Result {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    if ImageStore.isImage(url) {
                        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                        guard info.isRegularFile == true else { throw AttachmentError.unsupported }
                        guard (info.fileSize ?? 0) <= DocumentReader.maxFileBytes else { throw AttachmentError.tooLarge }
                        guard let name = ImageStore.save(fileURL: url) else {
                            throw AttachmentError.invalid("This image could not be opened.")
                        }
                        continuation.resume(returning: .image(name))
                    } else {
                        var document = try DocumentReader.read(url)
                        document.storedName = DocumentStore.save(fileURL: url)
                        continuation.resume(returning: .document(document))
                    }
                } catch {
                    continuation.resume(throwing: AttachmentError.invalid("\(url.lastPathComponent): \(error.localizedDescription)"))
                }
            }
        }
    }

    static func load(_ provider: NSItemProvider) async throws -> Result {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            let url: URL = try await withCheckedThrowingContinuation { continuation in
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { item, error in
                    if let error { continuation.resume(throwing: error); return }
                    // Finder may supply a file-reference URL encoded as Data.
                    let raw = (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) } ?? (item as? URL)
                    guard let url = (raw as NSURL?)?.filePathURL ?? raw, url.isFileURL else {
                        continuation.resume(throwing: AttachmentError.unsupported)
                        return
                    }
                    continuation.resume(returning: url)
                }
            }
            return try await load(url)
        }
        guard provider.canLoadObject(ofClass: NSImage.self) else { throw AttachmentError.unsupported }
        let image: NSImage = try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadObject(ofClass: NSImage.self) { item, error in
                if let error { continuation.resume(throwing: error); return }
                guard let image = item as? NSImage else {
                    continuation.resume(throwing: AttachmentError.invalid("This image could not be opened."))
                    return
                }
                continuation.resume(returning: image)
            }
        }
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                if let name = ImageStore.save(image) { continuation.resume(returning: .image(name)) }
                else { continuation.resume(throwing: AttachmentError.invalid("This image could not be opened.")) }
            }
        }
    }
}
