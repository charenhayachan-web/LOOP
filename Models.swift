import Foundation

enum MediaKind: String, Codable {
    case audio, image, video, document, other
    static func of(_ name: String) -> Self {
        switch (name as NSString).pathExtension.lowercased() {
        case "mp3","wav","m4a","aac","aiff","aif","flac","caf","alac","mp4a": return .audio
        case "jpg","jpeg","png","webp","gif","heic","bmp","tiff": return .image
        case "mp4","mov","m4v": return .video
        case "txt","md","pdf","html","htm","rtf": return .document
        default: return .other
        }
    }
}
struct MediaFile: Codable, Identifiable, Equatable {
    var id = UUID()
    var workID: UUID
    var path: String
    var bytes: Int64
    var digest: String
    var duration: Double = 0
    var favorite = false
    var tags: [String] = []
    var playCount = 0
    var position: Double = 0
    var name: String { (path as NSString).lastPathComponent }
    var parent: String { (path as NSString).deletingLastPathComponent }
    var kind: MediaKind { .of(path) }
}
struct Work: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var created = Date()
    var fingerprint = ""
    var sourceDigest: String? = nil
    var coverID: UUID? = nil
    var favorite = false
    var tags: [String] = []
    var folders: [String] = []
}
struct Playlist: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var trackIDs: [UUID] = []
}
struct HistoryItem: Codable, Identifiable {
    var id = UUID()
    var created = Date()
    var queue: PlaybackQueue
    var position: Double
}
struct LibraryState: Codable {
    var works: [Work] = []
    var files: [MediaFile] = []
    var playlists: [Playlist] = []
    var queue = PlaybackQueue()
    var position: Double = 0
    var history: [HistoryItem] = []
    var hideMetadata = false
    var folderMode = false
}
func durationText(_ time: Double) -> String {
    guard time.isFinite, time>=0 else { return "0:00" }
    let t=Int(time); return t>=3600 ? String(format:"%d:%02d:%02d",t/3600,t/60%60,t%60) : String(format:"%d:%02d",t/60,t%60)
}
func byteText(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
func natural(_ a: String, _ b: String) -> Bool { a.localizedStandardCompare(b) == .orderedAscending }
