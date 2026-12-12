import Foundation
import Combine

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
        let res = hd_connect() as? [AnyHashable: Any] ?? [:]
        connected = res["ok"] as? Bool ?? false
        controlSummary = res["control"] as? String ?? (connected ? "ok" : "failed")
    }

    func grantAndList(path: String) -> (resolvedPath: String, items: [FileItem], statusText: String) {
        ensureConnected()
        let target = normalizePath(path)

        let fidRes = hd_fid_grant(target) as? [AnyHashable: Any] ?? [:]
        var resolved = (fidRes["resolved"] as? String) ?? ""
        var granted = fidRes["ok"] as? Bool ?? false
        var routeUsed = "fid="

        if resolved.isEmpty || !granted {
            let directRes = hd_grant(target) as? [AnyHashable: Any] ?? [:]
            if let rPath = directRes["resolvedPath"] as? String, !rPath.isEmpty {
                resolved = normalizePath(rPath)
            }
            if directRes["ok"] as? Bool == true {
                granted = true
                routeUsed = "bookmark"
            }
        } else {
            resolved = normalizePath(resolved)
        }

        if resolved.isEmpty {
            resolved = target
        }

        let listRes = hd_list(resolved) as? [AnyHashable: Any] ?? [:]
        let listOk = listRes["ok"] as? Bool ?? false
        let rawList = listRes["entries"] as? [[AnyHashable: Any]] ?? []
        let items = rawList.map(FileItem.init)
        let errnoNum = (listRes["errnoValue"] as? NSNumber)?.intValue ?? 0

        let statusText = "[\(routeUsed)] grant=\(granted) list=\(listOk) entries=\(items.count)" +
            (listOk ? "" : " errno=\(errnoNum)")
        return (resolved, items, statusText)
    }

    func readChunk(path: String, offset: UInt64, maxBytes: UInt64) -> (data: Data, totalSize: UInt64, errno: Int?) {
        let target = normalizePath(path)
        let res = hd_read(target, offset, maxBytes) as? [AnyHashable: Any] ?? [:]
        let total = (res["size"] as? NSNumber)?.uint64Value ?? 0
        if res["ok"] as? Bool == true, let data = res["data"] as? Data {
            return (data, total, nil)
        }
        let code = (res["errnoValue"] as? NSNumber)?.intValue ?? -1
        return (Data(), total, code)
    }

    func refreshIdentity() {
        let idRes = hd_identity() as? [AnyHashable: Any] ?? [:]
        let bundle = idRes["bundleID"] as? String ?? "?"
        let os = idRes["os"] as? String ?? "?"
        let build = idRes["build"] as? String ?? "?"
        let machine = idRes["machine"] as? String ?? "?"
        let uid = idRes["uid"] as? NSNumber
        identityInfo = "\(bundle) • iOS \(os) (\(build)) • \(machine) • uid=\(uid?.stringValue ?? "?")"
    }
}
