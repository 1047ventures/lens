import Foundation
import AppKit
import UniformTypeIdentifiers

/// Turns files the user attaches in Ask Lens into what Claude can read: photos (shrunk to a sensible
/// size), PDFs, and plain text such as CSV or notes.
enum Attachments {
    static let maxPDFBytes = 30 * 1024 * 1024
    static let maxTextChars = 400_000

    /// Content blocks for Claude, plus the names of files that couldn't be read.
    static func blocks(for urls: [URL]) -> ([[String: Any]], [String]) {
        var blocks: [[String: Any]] = [], skipped: [String] = []
        for url in urls {
            let type = UTType(filenameExtension: url.pathExtension.lowercased())
            if type?.conforms(to: .image) == true, let data = jpeg(url) {
                blocks.append(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": data.base64EncodedString()]])
            } else if type?.conforms(to: .pdf) == true, let data = try? Data(contentsOf: url), data.count <= maxPDFBytes {
                blocks.append(["type": "document", "title": url.lastPathComponent,
                               "source": ["type": "base64", "media_type": "application/pdf", "data": data.base64EncodedString()]])
            } else if ["pages", "key", "numbers"].contains(url.pathExtension.lowercased()), let preview = iWorkPreview(url) {
                // Pages, Keynote and Numbers files keep a preview of the document inside them.
                if preview.isPDF {
                    blocks.append(["type": "document", "title": url.lastPathComponent,
                                   "source": ["type": "base64", "media_type": "application/pdf", "data": preview.data.base64EncodedString()]])
                } else {
                    blocks.append(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": preview.data.base64EncodedString()]])
                }
            } else if ["docx", "doc", "rtf", "odt"].contains(url.pathExtension.lowercased()),
                      let doc = try? NSAttributedString(url: url, options: [:], documentAttributes: nil), !doc.string.isEmpty {
                // Word and similar documents: their text.
                blocks.append(["type": "text", "text": "<file name=\"\(url.lastPathComponent)\">\n\(doc.string.prefix(maxTextChars))\n</file>"])
            } else if type?.conforms(to: .text) == true || ["csv", "md", "json", "txt", "eml", "vtt", "srt"].contains(url.pathExtension.lowercased()),
                      let text = try? String(contentsOf: url, encoding: .utf8) {
                blocks.append(["type": "text", "text": "<file name=\"\(url.lastPathComponent)\">\n\(text.prefix(maxTextChars))\n</file>"])
            } else {
                skipped.append(url.lastPathComponent)
            }
        }
        return (blocks, skipped)
    }

    /// The preview Pages, Keynote and Numbers save inside a document: a PDF when there is one, else an image.
    private static func iWorkPreview(_ url: URL) -> (data: Data, isPDF: Bool)? {
        // A document saved as a folder package keeps its preview as a plain file.
        for name in ["QuickLook/Preview.pdf", "preview.pdf"] {
            let file = url.appendingPathComponent(name)
            if let data = try? Data(contentsOf: file), !data.isEmpty { return (data, true) }
        }
        // Otherwise the document is a zip file.
        for (name, isPDF) in [("QuickLook/Preview.pdf", true), ("preview.jpg", false), ("QuickLook/Thumbnail.jpg", false)] {
            let unzip = Process()
            unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
            unzip.arguments = ["-p", url.path, name]
            let pipe = Pipe()
            unzip.standardOutput = pipe
            unzip.standardError = FileHandle.nullDevice
            do { try unzip.run() } catch { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            unzip.waitUntilExit()
            if unzip.terminationStatus == 0, !data.isEmpty { return (data, isPDF) }
        }
        return nil
    }

    /// A JPEG no bigger than 2000 px on the long side (works for HEIC, RAW previews, PNG…).
    private static func jpeg(_ url: URL) -> Data? {
        guard let image = NSImage(contentsOf: url), let rep = image.representations.first else { return nil }
        let w = CGFloat(max(rep.pixelsWide, 1)), h = CGFloat(max(rep.pixelsHigh, 1))
        let scale = min(1, 2000 / max(w, h))
        let size = NSSize(width: (w * scale).rounded(), height: (h * scale).rounded())
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.82])
    }
}

// MARK: Checking and keeping dropped or pasted files

extension Attachments {
    /// What Ask Lens can read, in plain words, for when a file can't be attached.
    static let kindsSummary = "Lens can read photos, PDFs, Word, Pages, Keynote, Numbers and text files."

    /// Why a file can't be attached, or nil when it can (the same rules `blocks(for:)` uses).
    static func problem(with url: URL) -> String? {
        let name = "\u{201C}\(url.lastPathComponent)\u{201D}"
        let ext = url.pathExtension.lowercased()
        let type = UTType(filenameExtension: ext)
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else {
            return "\(name) couldn't be found."
        }
        if ["pages", "key", "numbers"].contains(ext) { return nil }
        if isFolder.boolValue { return "\(name) is a folder. Drag in the files inside it instead." }
        if type?.conforms(to: .image) == true { return nil }
        if type?.conforms(to: .pdf) == true {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return size <= maxPDFBytes ? nil : "\(name) is too big. PDFs can be up to \(maxPDFBytes / 1024 / 1024) MB."
        }
        if ["docx", "doc", "rtf", "odt", "csv", "md", "json", "txt", "eml", "vtt", "srt"].contains(ext) { return nil }
        if type?.conforms(to: .text) == true { return nil }
        return "\(name) can't be attached. \(kindsSummary)"
    }

    /// A private folder for pictures that arrive without a file of their own (pasted screenshots,
    /// photos from the Photos app, images from a web page). Cleared each time Lens starts.
    private static let holdingFolder: URL = {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Ask Lens attachments", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        return dir
    }()

    /// A new spot in the holding folder for a file with this name (each file gets its own folder so names stay as they were).
    private static func spot(named name: String) -> URL? {
        let dir = holdingFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) } catch { return nil }
        let clean = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return dir.appendingPathComponent(clean.isEmpty ? "Attachment" : clean)
    }

    /// `name` with the right extension for `type` when it doesn't already have one.
    private static func named(_ name: String?, type: UTType?) -> String {
        let base = (name?.isEmpty == false ? name! : "Attachment")
        let current = (base as NSString).pathExtension
        guard let ext = type?.preferredFilenameExtension,
              current.isEmpty || UTType(filenameExtension: current)?.isDynamic != false
        else { return base }
        return base + "." + ext
    }

    /// Copies a file the system hands over only for a moment (a drop from Photos or a browser).
    static func keep(_ file: URL, name: String?, type: UTType?) -> URL? {
        let wanted = name?.isEmpty == false ? named(name, type: type) : file.lastPathComponent
        guard let dest = spot(named: wanted) else { return nil }
        do { try FileManager.default.copyItem(at: file, to: dest); return dest } catch { return nil }
    }

    /// Saves picture or file data (a pasted screenshot) so it can be attached like any other file.
    static func save(_ data: Data, name: String, type: UTType?) -> URL? {
        guard let dest = spot(named: named(name, type: type)) else { return nil }
        do { try data.write(to: dest); return dest } catch { return nil }
    }

    /// Fetches a picture or PDF dragged from a web page. Nil when the link isn't one.
    static func download(_ link: URL) async -> URL? {
        guard ["http", "https"].contains(link.scheme?.lowercased() ?? "") else { return nil }
        guard let (data, response) = try? await URLSession.shared.data(from: link),
              let mime = response.mimeType, let type = UTType(mimeType: mime),
              type.conforms(to: .image) || type.conforms(to: .pdf), data.count <= maxPDFBytes else { return nil }
        let base = (link.lastPathComponent as NSString).deletingPathExtension
        let name = base.isEmpty || base == "/" ? "Picture" : base
        return save(data, name: name + "." + (type.preferredFilenameExtension ?? (type.conforms(to: .pdf) ? "pdf" : "jpg")), type: type)
    }
}
