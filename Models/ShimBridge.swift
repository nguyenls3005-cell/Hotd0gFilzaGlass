import Foundation
import Combine

enum ShimError: LocalizedError {
    case invalidName(String)
    case readFailed(Int)
    case writeFailed(String)
    case deleteFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidName(let msg): return msg
        case .readFailed(let code): return "Read failed (errno=\(code))"
        case .writeFailed(let msg): return msg
        case .deleteFailed(let msg): return msg
        }
    }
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
    let readable: Bool
    let writable: Bool

    var opensAsFolder: Bool {
        isDir || linkIsDir
    }

    var systemIcon: String {
        if opensAsFolder { return "folder.fill" }
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "plist": return "list.bullet.rectangle.portrait"
        case "json", "xml", "yaml", "yml": return "curlybraces"
        case "db", "sqlite", "sqlite3": return "cylinder"
        case "log", "txt", "md", "sh", "conf", "cfg": return "doc.text"
        case "png", "jpg", "jpeg", "webp", "heic": return "photo"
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

    func ensureConnected() {
        if connected { return }
        let res = asDict(hd_connect())
        connected = res["ok"] as? Bool ?? false
        controlSummary = res["control"] as? String ?? (connected ? "ok" : "failed")
    }

    @discardableResult
    func grantAccess(for path: String) -> (granted: Bool, resolvedPath: String, route: String) {
        ensureConnected()
        let target = normalizePath(path)

        let fidRes = asDict(hd_fid_grant(target))
        var resolved = (fidRes["resolved"] as? String) ?? ""
        var granted = fidRes["ok"] as? Bool ?? false
        var route = "fid="

        if resolved.isEmpty || !granted {
            let directRes = asDict(hd_grant(target))
            if let rPath = directRes["resolvedPath"] as? String, !rPath.isEmpty {
                resolved = normalizePath(rPath)
            }
            if directRes["ok"] as? Bool == true {
                granted = true
                route = "bookmark"
            }
        } else {
            resolved = normalizePath(resolved)
        }

        if resolved.isEmpty {
            resolved = target
        }
        return (granted, resolved, route)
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

    func readEntireFile(path: String, maxCap: UInt64 = 1_048_576) -> (data: Data, totalSize: UInt64, error: String?) {
        let first = readChunk(path: path, offset: 0, maxBytes: maxCap)
        if let code = first.errno {
            return (Data(), first.totalSize, ShimError.readFailed(code).errorDescription)
        }
        return (first.data, first.totalSize, nil)
    }

    func createFile(in directory: String, name: String, initialContent: String = "") -> Result<String, ShimError> {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, !cleanName.contains("/") else {
            return .failure(.invalidName("Enter a valid file name without slashes."))
        }
        let g = grantAccess(for: directory)
        let fullPath = (g.resolvedPath as NSString).appendingPathComponent(cleanName)
        let data = Data(initialContent.utf8)
        do {
            try data.write(to: URL(fileURLWithPath: fullPath), options: .atomic)
            logs.append("[file] created \(fullPath) (\(data.count) B)")
            return .success(fullPath)
        } catch {
            let msg = "Create file failed: \(error.localizedDescription)"
            logs.append("[file] \(msg)")
            return .failure(.writeFailed(msg))
        }
    }

    func createFolder(in directory: String, name: String) -> Result<String, ShimError> {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, !cleanName.contains("/") else {
            return .failure(.invalidName("Enter a valid folder name without slashes."))
        }
        let g = grantAccess(for: directory)
        let fullPath = (g.resolvedPath as NSString).appendingPathComponent(cleanName)
        do {
            try FileManager.default.createDirectory(atPath: fullPath, withIntermediateDirectories: false)
            logs.append("[dir] created \(fullPath)")
            return .success(fullPath)
        } catch {
            let msg = "Create folder failed: \(error.localizedDescription)"
            logs.append("[dir] \(msg)")
            return .failure(.writeFailed(msg))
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
            return .failure(.writeFailed(msg))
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
