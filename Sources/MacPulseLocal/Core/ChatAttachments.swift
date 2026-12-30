import AppKit
import PDFKit
import UniformTypeIdentifiers

struct ChatMessage: Codable, Identifiable {
    var id = UUID()
    let role: String
    let content: String
    var images: [String]? = nil

    enum CodingKeys: String, CodingKey { case role, content, images }
    init(role: String, content: String, images: [String]? = nil) {
        self.role = role; self.content = content; self.images = images
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        role = try c.decode(String.self, forKey: .role)
        content = try c.decode(String.self, forKey: .content)
        images = try c.decodeIfPresent([String].self, forKey: .images)
    }
}

struct ChatAttachment: Identifiable {
    let id = UUID()
    let name: String
    let image: Data?
    let text: String?

    static func load(_ url: URL) throws -> Self {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 8_000_000 else { throw CocoaError(.fileReadTooLarge) }
        let type = UTType(filenameExtension: url.pathExtension)
        if type?.conforms(to: .image) == true {
            guard let image = NSImage(contentsOf: url),
                  let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
                  let png = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileReadCorruptFile) }
            return Self(name: url.lastPathComponent, image: png, text: nil)
        }
        if type?.conforms(to: .pdf) == true {
            guard let document = PDFDocument(url: url), let text = document.string else { throw CocoaError(.fileReadCorruptFile) }
            return Self(name: url.lastPathComponent, image: nil, text: String(text.prefix(40000)))
        }
        guard type?.conforms(to: .text) == true || ["json", "md", "swift", "py", "js", "csv", "log"].contains(url.pathExtension.lowercased()),
              let text = try? String(contentsOf: url, encoding: .utf8) else { throw CocoaError(.fileReadUnsupportedScheme) }
        return Self(name: url.lastPathComponent, image: nil, text: String(text.prefix(40000)))
    }
}
