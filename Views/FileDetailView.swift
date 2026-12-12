import SwiftUI

struct FileDetailView: View {
    let item: FileItem

    @StateObject private var bridge = ShimBridge.shared
    @State private var editableText = ""
    @State private var rawBytes = Data()
    @State private var totalBytes: UInt64 = 0
    @State private var viewMode: ViewMode = .text
    @State private var isEditing = false
    @State private var statusMessage = ""
    @State private var errorMessage = ""
    @State private var shareURL: URL? = nil
    @State private var showShareSheet = false

    enum ViewMode: String, CaseIterable {
        case text = "Text"
        case hex = "Hex"
        case plist = "Plist"
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
                .padding(.horizontal)
                .padding(.vertical, 10)

            Divider()

            if !errorMessage.isEmpty {
                ContentUnavailableView(
                    "Unable to Read File",
                    systemImage: "exclamationmark.triangle",
                    description: Text(errorMessage)
                )
            } else if isEditing {
                TextEditor(text: $editableText)
                    .font(.system(.footnote, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(8)
            } else {
                ScrollView {
                    Text(renderedOutput)
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
            }

            if !statusMessage.isEmpty {
                Divider()
                HStack {
                    Text(statusMessage)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal)
                .padding(.vertical, 6)
            }
        }
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if isEditing {
                    Button("Save") {
                        saveChanges()
                    }
                    .buttonStyle(.glassProminent)

                    Button("Cancel") {
                        editableText = String(decoding: rawBytes, as: UTF8.self)
                        isEditing = false
                    }
                    .buttonStyle(.glass)
                } else {
                    Button {
                        switch bridge.exportItemToTemp(item: item) {
                        case .success(let url):
                            shareURL = url
                            showShareSheet = true
                        case .failure(let err):
                            statusMessage = err.localizedDescription
                        }
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .buttonStyle(.glass)

                    Button("Edit") {
                        editableText = String(decoding: rawBytes, as: UTF8.self)
                        viewMode = .text
                        isEditing = true
                    }
                    .buttonStyle(.glass)
                }
            }
        }
        .sheet(isPresented: $showShareSheet) {
            if let url = shareURL {
                ShareActivityView(activityItems: [url])
            }
        }
        .onAppear {
            loadFile()
        }
    }

    private var headerBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.path)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .textSelection(.enabled)

            HStack {
                Text("\(item.modeString) • \(totalBytes) B")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)

                Spacer()

                Picker("Mode", selection: $viewMode) {
                    ForEach(ViewMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 170)
                .disabled(isEditing)
            }
        }
    }

    private var renderedOutput: String {
        switch viewMode {
        case .text:
            return String(decoding: rawBytes, as: UTF8.self)
        case .hex:
            let arr = [UInt8](rawBytes)
            var lines: [String] = []
            lines.reserveCapacity((arr.count / 16) + 1)
            for idx in stride(from: 0, to: arr.count, by: 16) {
                let slice = arr[idx..<min(idx + 16, arr.count)]
                let hex = slice.map { String(format: "%02x", $0) }.joined(separator: " ")
                let ascii = slice.map { b -> String in
                    (32...126).contains(b) ? String(UnicodeScalar(b)) : "."
                }.joined()
                lines.append(String(format: "%08x  %-47s  %@", idx, hex, ascii))
            }
            return lines.joined(separator: "\n")
        case .plist:
            var fmt = PropertyListSerialization.PropertyListFormat.xml
            if let obj = try? PropertyListSerialization.propertyList(
                from: rawBytes,
                options: [],
                format: &fmt
            ), let xmlData = try? PropertyListSerialization.data(
                fromPropertyList: obj,
                format: .xml,
                options: 0
            ) {
                return String(decoding: xmlData, as: UTF8.self)
            }
            return "Not a valid Property List — showing UTF-8:\n\n" + String(decoding: rawBytes, as: UTF8.self)
        }
    }

    private func loadFile() {
        let out = bridge.readEntireFile(path: item.path)
        rawBytes = out.data
        totalBytes = out.totalSize
        editableText = String(decoding: out.data, as: UTF8.self)
        if let err = out.error {
            errorMessage = err
            statusMessage = ""
        } else {
            errorMessage = ""
            statusMessage = "Loaded \(rawBytes.count) / \(totalBytes) B"
        }
    }

    private func saveChanges() {
        switch bridge.saveFileContent(path: item.path, content: editableText) {
        case .success(let written):
            isEditing = false
            loadFile()
            statusMessage = "Saved \(written) B"
        case .failure(let err):
            statusMessage = err.localizedDescription
        }
    }
}
