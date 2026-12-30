import AppKit
import UniformTypeIdentifiers

struct ScreenshotRecord: Codable, Identifiable {
    let id: UUID
    let date: Date
}

@MainActor
final class ScreenshotHistory: ObservableObject {
    @Published private(set) var records: [ScreenshotRecord] = []
    @Published var captureSound: Bool {
        didSet { UserDefaults.standard.set(captureSound, forKey: "screenshotCaptureSound") }
    }
    @Published var retentionDays: Int {
        didSet { UserDefaults.standard.set(retentionDays, forKey: "screenshotRetention"); prune() }
    }
    private var timer: Timer?
    private let folder: URL
    private var index: URL { folder.appending(path: "index.json") }

    init() {
        captureSound = UserDefaults.standard.object(forKey: "screenshotCaptureSound") as? Bool ?? true
        retentionDays = UserDefaults.standard.object(forKey: "screenshotRetention") as? Int ?? 7
        folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "MacPulse Local/Screenshots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: folder.appending(path: "index.json")),
           let saved = try? JSONDecoder().decode([ScreenshotRecord].self, from: data) { records = saved }
        prune()
        let timer = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.prune() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
    private func url(_ record: ScreenshotRecord) -> URL { folder.appending(path: record.id.uuidString + ".png") }
    func image(_ record: ScreenshotRecord) -> NSImage? { NSImage(contentsOf: url(record)) }
    private func saveIndex() {
        if let data = try? JSONEncoder().encode(records) { try? data.write(to: index, options: .atomic) }
    }
    func add(_ image: NSImage) {
        if captureSound { NSSound(named: "Pop")?.play() }
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else { return }
        let record = ScreenshotRecord(id: UUID(), date: Date())
        guard (try? png.write(to: url(record), options: .atomic)) != nil else { return }
        records.insert(record, at: 0)
        prune()
    }
    func remove(_ record: ScreenshotRecord) {
        try? FileManager.default.removeItem(at: url(record))
        records.removeAll { $0.id == record.id }
        saveIndex()
    }
    func clear() {
        for record in records { try? FileManager.default.removeItem(at: url(record)) }
        records = []
        saveIndex()
    }
    private func prune() {
        if retentionDays > 0 {
            let cutoff = Date().addingTimeInterval(-Double(retentionDays) * 86400)
            let expired = records.filter { $0.date < cutoff }
            for record in expired { try? FileManager.default.removeItem(at: url(record)) }
            records.removeAll { $0.date < cutoff }
        }
        saveIndex()
    }
}
