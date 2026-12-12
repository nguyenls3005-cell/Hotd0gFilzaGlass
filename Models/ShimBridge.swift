import Foundation
import Combine

enum ShimError: LocalizedError {
    case invalidPath(String)
    case readFailed(Int)
    case transferFailed(String)
    case deleteFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidPath(let msg): return msg
        case .readFailed(let code): return "Read failed (errno=\(code))"
        case .transferFailed(let msg): return msg
        case .deleteFailed(let msg): return msg
        }
    }
}

enum ClipboardOperation: Equatable {
    case copy
    case move
}

struct ClipboardItem: Equatable {
    let sourcePath: String
    let name: String
    let operation: ClipboardOperation
}

struct AccessibleRoot: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let path: String
    let iconName: String
}

struct FileItem: Identifiable, Hashable {
    let id: String
    let name: String
    let path: String
    let isDir: Bool
    let isLink: Bool
    let linkTarget: String
    let linkIsDir: Bool
    let size: UInt64
    let modeString: String
    let uid: UInt32
    let gid: UInt32
    let mtime: TimeInterval
    let readable: Bool
    let writable: Bool

    var opensAsFolder: Bool {
        isDir || linkIsDir
    }

    var systemIcon: String {
        if opensAsFolder {
            return isLink ? "arrow.up.forward.folder.fill" : "folder.fill"
        }
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "plist": return "list.bullet.rectangle.portrait"
        case "json", "xml", "yaml", "yml": return "curlybraces"
        case "db", "sqlite", "sqlite3": return "cylinder"
        case "log", "txt", "md", "sh", "conf", "cfg": return "doc.text"
        case "png", "jpg", "jpeg", "webp", "heic": return "photo"
        case "ipa", "zip", "deb", "tar", "gz": return "archivebox"
        default: return "doc"
        }
    }

    init(dict: [AnyHashable: Any]) {
        let p = dict["path"] as? String ?? ""
        self.id = p.isEmpty ? UUID().uuidString : p
        self.name = dict["name"] as? String ?? ""
        self.path = p
        self.isDir = dict["isDir"] as? Bool ?? false
        self.isLink = dict["isLink"] as? Bool ?? false
        self.linkTarget = dict["linkTarget"] as? String ?? ""
        self.linkIsDir = dict["linkIsDir"] as? Bool ?? false
        self.size = (dict["size"] as? NSNumber)?.uint64Value ?? 0
        self.modeString = dict["modeString"] as? String ?? "?????????"
        self.uid = (dict["uid"] as? NSNumber)?.uint32Value ?? 0
        self.gid = (dict["gid"] as? NSNumber)?.uint32Value ?? 0
        self.mtime = (dict["mtime"] as? NSNumber)?.doubleValue ?? 0
        self.readable = dict["readable"] as? Bool ?? false
        self.writable = dict["writable"] as? Bool ?? false
    }
}

@MainActor
final class ShimBridge: ObservableObject {
    static let shared = ShimBridge()

    @Published var connected = false
    @Published var controlSummary = "disconnected"
    @Published var logs: [String] = []
    @Published var identityInfo = ""
    @Published var clipboard: ClipboardItem? = nil

    private var connectionAttempted = false

    static let accessibleRoots: [AccessibleRoot] = [
        AccessibleRoot(
            id: "mg",
            title: "MobileGestalt Cache",
            subtitle: "/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache/Library/Caches",
            path: "/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache/Library/Caches",
            iconName: "cpu"
        ),
        AccessibleRoot(
            id: "profiles",
            title: "ConfigurationProfiles",
            subtitle: "/private/var/mobile/Library/ConfigurationProfiles",
            path: "/private/var/mobile/Library/ConfigurationProfiles",
            iconName: "doc.badge.gearshape"
        ),
        AccessibleRoot(
            id: "appgroups",
            title: "AppGroup Containers",
            subtitle: "/private/var/mobile/Containers/Shared/AppGroup",
            path: "/private/var/mobile/Containers/Shared/AppGroup",
            iconName: "square.grid.2x2"
        ),
        AccessibleRoot(
            id: "systemdata",
            title: "System Data",
            subtitle: "/private/var/mobile/Library",
            path: "/private/var/mobile/Library",
            iconName: "externaldrive"
        ),
        AccessibleRoot(
            id: "docs",
            title: "My Documents",
            subtitle: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.path ?? "/var/mobile/Containers/Data/Application",
            path: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.path ?? "/private/var/mobile/Library",
            iconName: "folder"
        )
    ]

    private init() {
        hd_set_logger { [weak self] line in
            let text = line ?? ""
            Task { @MainActor in
                self?.logs.append(text)
            }
        }
    }

    private func asDict(_ raw: Any?) -> [AnyHashable: Any] {
        raw as? [AnyHashable: Any] ?? [:]
    }

    func normalizePath(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "/private/var/mobile/Library" }
        let withLeadingSlash = trimmed.hasPrefix("/") ? trimmed : "/" + trimmed
        if withLeadingSlash == "/var" || withLeadingSlash.hasPrefix("/var/") {
            return "/private" + withLeadingSlash
        }
        return withLeadingSlash
    }

    func ensureConnectedOnce() {
        guard !connectionAttempted else { return }
        connectionAttempted = true
        let res = asDict(hd_connect())
        connected = res["ok"] as? Bool ?? false
        controlSummary = res["control"] as? String ?? (connected ? "ok" : "failed")
    }

    @discardableResult
    func grantAccess(for path: String) -> (granted: Bool, resolvedPath: String, route: String) {
        ensureConnectedOnce()
        let target = normalizePath(path)

        // Fast direct check first so already-readable directories never stall.
        let directStatus = asDict(hd_status(target))
        if (directStatus["listable"] as? Bool == true) || (directStatus["readable"] as? Bool == true) {
            return (true, target, "direct")
        }

        // Route 1: LocalStorage fid= grant
        let fidRes = asDict(hd_fid_grant(target))
        if fidRes["ok"] as? Bool == true {
            let resolved = normalizePath((fidRes["resolved"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? target)
            return (true, resolved, "fid=")
        }

        // Route 2: PhotosFileProvider traversal for Media / Containers
        if target.hasPrefix("/private/var/mobile/Media") || target.hasPrefix("/private/var/mobile/Containers") {
            let photosRes = asDict(hd_photos_grant(target))
            if photosRes["ok"] as? Bool == true {
                let resolved = normalizePath((photosRes["url"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? target)
                return (true, resolved, "photos")
            }
        }

        // Route 3: VoiceShortcuts bookmark scope grant
        let bmRes = asDict(hd_grant(target))
        if bmRes["ok"] as? Bool == true {
            let resolved = normalizePath((bmRes["resolvedPath"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? target)
            return (true, resolved, "bookmark")
        }

        return (false, target, "none")
    }

    func grantAndList(path: String) -> (resolvedPath: String, items: [FileItem], statusText: String) {
        let g = grantAccess(for: path)
        let listRes = asDict(hd_list(g.resolvedPath))
        let listOk = listRes["ok"] as? Bool ?? false
        let rawList = listRes["entries"] as? [[AnyHashable: Any]] ?? []
        let items = rawList.map(FileItem.init)
        let errnoNum = (listRes["errnoValue"] as? NSNumber)?.intValue ?? 0

        let statusText = "[\(g.route)] grant=\(g.granted) list=\(listOk) items=\(items.count)" +
            (listOk ? "" : " errno=\(errnoNum)")
        return (g.resolvedPath, items, statusText)
    }

    func readChunk(path: String, offset: UInt64, maxBytes: UInt64) -> (data: Data, totalSize: UInt64, errno: Int?) {
        let target = normalizePath(path)
        let res = asDict(hd_read(target, offset, maxBytes))
        let total = (res["size"] as? NSNumber)?.uint64Value ?? 0
        if res["ok"] as? Bool == true, let data = res["data"] as? Data {
            return (data, total, nil)
        }
        let code = (res["errnoValue"] as? NSNumber)?.intValue ?? -1
        return (Data(), total, code)
    }

    func readEntireFile(path: String, maxCap: UInt64 = 2_097_152) -> (data: Data, totalSize: UInt64, error: String?) {
        let first = readChunk(path: path, offset: 0, maxBytes: maxCap)
        if let code = first.errno {
            return (Data(), first.totalSize, ShimError.readFailed(code).errorDescription)
        }
        return (first.data, first.totalSize, nil)
    }

    func stageClipboard(item: FileItem, operation: ClipboardOperation) {
        clipboard = ClipboardItem(sourcePath: normalizePath(item.path), name: item.name, operation: operation)
        logs.append("[clipboard] \(operation == .copy ? "copy" : "move") <- \(item.path)")
    }

    func pasteClipboard(into destinationDir: String) -> Result<String, ShimError> {
        guard let clip = clipboard else {
            return .failure(.invalidPath("Clipboard is empty."))
        }
        let destGrant = grantAccess(for: destinationDir)
        let destURL = URL(fileURLWithPath: destGrant.resolvedPath).appendingPathComponent(clip.name)
        let srcURL = URL(fileURLWithPath: clip.sourcePath)
        _ = grantAccess(for: (clip.sourcePath as NSString).deletingLastPathComponent)

        let fm = FileManager.default
        do {
            if fm.fileExists(atPath: destURL.path) {
                try fm.removeItem(at: destURL)
            }
            switch clip.operation {
            case .copy:
                try fm.copyItem(at: srcURL, to: destURL)
                logs.append("[copy] \(srcURL.path) -> \(destURL.path)")
            case .move:
                try fm.moveItem(at: srcURL, to: destURL)
                clipboard = nil
                logs.append("[move] \(srcURL.path) -> \(destURL.path)")
            }
            return .success(destURL.path)
        } catch {
            let msg = "Paste failed: \(error.localizedDescription)"
            logs.append("[clipboard] \(msg)")
            return .failure(.transferFailed(msg))
        }
    }

    func importExternalFile(from pickedURL: URL, into destinationDir: String) -> Result<String, ShimError> {
        let accessed = pickedURL.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                pickedURL.stopAccessingSecurityScopedResource()
            }
        }

        let destGrant = grantAccess(for: destinationDir)
        let fileName = pickedURL.lastPathComponent.isEmpty ? "imported_file" : pickedURL.lastPathComponent
        let targetURL = URL(fileURLWithPath: destGrant.resolvedPath).appendingPathComponent(fileName)

        do {
            let data = try Data(contentsOf: pickedURL)
            if FileManager.default.fileExists(atPath: targetURL.path) {
                try FileManager.default.removeItem(at: targetURL)
            }
            try data.write(to: targetURL, options: .atomic)
            logs.append("[import] \(pickedURL.lastPathComponent) -> \(targetURL.path) (\(data.count) B)")
            return .success(targetURL.path)
        } catch {
            let msg = "Import failed: \(error.localizedDescription)"
            logs.append("[import] \(msg)")
            return .failure(.transferFailed(msg))
        }
    }

    func exportItemToTemp(item: FileItem) -> Result<URL, ShimError> {
        let exportDir = FileManager.default.temporaryDirectory.appendingPathComponent("FilzaExport", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)
            let destURL = exportDir.appendingPathComponent(item.name)
            if FileManager.default.fileExists(atPath: destURL.path) {
                try FileManager.default.removeItem(at: destURL)
            }

            if item.opensAsFolder {
                let g = grantAccess(for: item.path)
                try FileManager.default.copyItem(atPath: g.resolvedPath, toPath: destURL.path)
            } else {
                let read = readEntireFile(path: item.path, maxCap: 16_777_216)
                if let err = read.error {
                    return .failure(.transferFailed(err))
                }
                try read.data.write(to: destURL, options: .atomic)
            }
            logs.append("[export] staged \(destURL.path)")
            return .success(destURL)
        } catch {
            let msg = "Export failed: \(error.localizedDescription)"
            logs.append("[export] \(msg)")
            return .failure(.transferFailed(msg))
        }
    }

    func renameItem(item: FileItem, newName: String) -> Result<String, ShimError> {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !clean.contains("/") else {
            return .failure(.invalidPath("Enter a valid name without slashes."))
        }
        let parent = (normalizePath(item.path) as NSString).deletingLastPathComponent
        _ = grantAccess(for: parent)
        let srcURL = URL(fileURLWithPath: normalizePath(item.path))
        let dstURL = URL(fileURLWithPath: parent).appendingPathComponent(clean)
        do {
            try FileManager.default.moveItem(at: srcURL, to: dstURL)
            logs.append("[rename] \(srcURL.lastPathComponent) -> \(clean)")
            return .success(dstURL.path)
        } catch {
            let msg = "Rename failed: \(error.localizedDescription)"
            logs.append("[rename] \(msg)")
            return .failure(.transferFailed(msg))
        }
    }

    func saveFileContent(path: String, content: String) -> Result<Int, ShimError> {
        let target = normalizePath(path)
        let parent = (target as NSString).deletingLastPathComponent
        _ = grantAccess(for: parent)
        let data = Data(content.utf8)
        do {
            try data.write(to: URL(fileURLWithPath: target), options: .atomic)
            logs.append("[save] wrote \(data.count) B to \(target)")
            return .success(data.count)
        } catch {
            let msg = "Save failed: \(error.localizedDescription)"
            logs.append("[save] \(msg)")
            return .failure(.transferFailed(msg))
        }
    }

    func deleteItem(at path: String) -> Result<Void, ShimError> {
        let target = normalizePath(path)
        let parent = (target as NSString).deletingLastPathComponent
        _ = grantAccess(for: parent)
        do {
            try FileManager.default.removeItem(atPath: target)
            logs.append("[delete] removed \(target)")
            return .success(())
        } catch {
            let msg = "Delete failed: \(error.localizedDescription)"
            logs.append("[delete] \(msg)")
            return .failure(.deleteFailed(msg))
        }
    }

    func refreshIdentity() {
        let idRes = asDict(hd_identity())
        let bundle = idRes["bundleID"] as? String ?? "?"
        let os = idRes["os"] as? String ?? "?"
        let build = idRes["build"] as? String ?? "?"
        let machine = idRes["machine"] as? String ?? "?"
        let uid = idRes["uid"] as? NSNumber
        identityInfo = "\(bundle) • iOS \(os) (\(build)) • \(machine) • uid=\(uid?.stringValue ?? "?")"
    }
}
