import SwiftUI

struct FileDetailView: View {
    let item: FileItem

    @StateObject private var bridge = ShimBridge.shared
    @State private var offset: UInt64 = 0
    @State private var pageSize: UInt64 = 8192
    @State private var totalBytes: UInt64 = 0
    @State private var bytes = Data()
    @State private var hexMode = false
    @State private var errorMsg = ""

    var body: some View {
        VStack(spacing: 0) {
            metadataBar
                .padding(.horizontal)
                .padding(.vertical, 10)

            Divider()

            HStack {
                Button("Prev") {
                    offset = offset >= pageSize ? offset - pageSize : 0
                    fetchPage()
                }
                .buttonStyle(.glass)
                .disabled(offset == 0)

                Button("Next") {
                    if offset + pageSize < totalBytes {
                        offset += pageSize
                        fetchPage()
                    }
                }
                .buttonStyle(.glass)
                .disabled(offset + pageSize >= totalBytes)

                Spacer()

                Text("\(offset)–\(min(offset + UInt64(bytes.count), totalBytes)) / \(totalBytes) B")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)

            Divider()

            if !errorMsg.isEmpty {
                ContentUnavailableView(
                    "Read Error",
                    systemImage: "exclamationmark.triangle",
                    description: Text(errorMsg)
                )
            } else {
                ScrollView {
                    Text(formattedText)
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
            }
        }
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            fetchPage()
        }
    }

    private var metadataBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.path)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .textSelection(.enabled)

            HStack {
                Text("\(item.modeString) • \(item.uid):\(item.gid)")
                    .font(.system(.caption2, design: .monospaced))
                Spacer()
                Picker("View", selection: $hexMode) {
                    Text("UTF-8").tag(false)
                    Text("Hex").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 120)
            }
        }
    }

    private var formattedText: String {
        if hexMode {
            let byteArray = [UInt8](bytes)
            var lines: [String] = []
            lines.reserveCapacity((byteArray.count / 16) + 1)
            for idx in stride(from: 0, to: byteArray.count, by: 16) {
                let slice = byteArray[idx..<min(idx + 16, byteArray.count)]
                let hexPart = slice.map { String(format: "%02x", $0) }.joined(separator: " ")
                let asciiPart = slice.map { b -> String in
                    (32...126).contains(b) ? String(UnicodeScalar(b)) : "."
                }.joined()
                lines.append(String(format: "%08llx  %-47s  %@", offset + UInt64(idx), hexPart, asciiPart))
            }
            return lines.joined(separator: "\n")
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private func fetchPage() {
        let out = bridge.readChunk(path: item.path, offset: offset, maxBytes: pageSize)
        bytes = out.data
        totalBytes = out.totalSize
        if let code = out.errno {
            errorMsg = "hd_read failed with errno=\(code)"
        } else {
            errorMsg = ""
        }
    }
}
