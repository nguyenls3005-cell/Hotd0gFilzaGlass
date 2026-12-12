import SwiftUI

struct FilzaBrowserView: View {
    @StateObject private var bridge = ShimBridge.shared

    @State private var pathInput: String
    @State private var activePath: String
    @State private var items: [FileItem] = []
    @State private var statusBanner = ""
    @State private var searchQuery = ""
    @State private var showConsole = false
    @State private var showIdentityCard = false

    init(startPath: String = "/private/var/mobile/Library") {
        let clean = startPath.hasPrefix("/var/") ? "/private" + startPath : startPath
        _pathInput = State(initialValue: clean)
        _activePath = State(initialValue: clean)
    }

    private var filteredItems: [FileItem] {
        guard !searchQuery.isEmpty else { return items }
        return items.filter { $0.name.localizedCaseInsensitiveContains(searchQuery) }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            List {
                Section {
                    HStack(spacing: 8) {
                        TextField("var/mobile/Library", text: $pathInput)
                            .font(.system(.footnote, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit { navigateToInput() }

                        Button("Go") {
                            navigateToInput()
                        }
                        .buttonStyle(.glassProminent)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            quickPathChip("Library", path: "/private/var/mobile/Library")
                            quickPathChip("Preferences", path: "/private/var/mobile/Library/Preferences")
                            quickPathChip("Caches", path: "/private/var/mobile/Library/Caches")
                            quickPathChip("Media", path: "/private/var/mobile/Media")
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text("Path & Shortcuts")
                }

                if !statusBanner.isEmpty {
                    Section {
                        Text(statusBanner)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }

                if showIdentityCard && !bridge.identityInfo.isEmpty {
                    Section("Process Identity") {
                        Text(bridge.identityInfo)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }

                Section("Items (\(filteredItems.count))") {
                    ForEach(filteredItems) { item in
                        if item.opensAsFolder {
                            NavigationLink(value: item.path) {
                                filzaRow(item)
                            }
                        } else {
                            NavigationLink(destination: FileDetailView(item: item)) {
                                filzaRow(item)
                            }
                        }
                    }
                }
            }
            .contentMargins(.bottom, 84, for: .scrollContent)

            liquidGlassDock
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
        }
        .navigationTitle(folderTitle)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: String.self) { destinationPath in
            FilzaBrowserView(startPath: destinationPath)
        }
        .searchable(text: $searchQuery, prompt: "Filter files or folders")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    load(path: activePath)
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.glass)
            }
        }
        .sheet(isPresented: $showConsole) {
            ShimConsoleSheet()
        }
        .onAppear {
            load(path: activePath)
        }
    }

    private var folderTitle: String {
        let last = activePath.split(separator: "/").last.map(String.init)
        return (last?.isEmpty == false) ? last! : "/"
    }

    private var liquidGlassDock: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 10) {
                Button {
                    bridge.refreshIdentity()
                    showIdentityCard.toggle()
                } label: {
                    Label("ID", systemImage: "person.badge.key")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.glass)

                Button {
                    showConsole = true
                } label: {
                    Label("Log (\(bridge.logs.count))", systemImage: "terminal")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.glass)

                Button {
                    load(path: "/private/var/mobile/Library")
                } label: {
                    Label("Library", systemImage: "folder.badge.gearshape")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.glassProminent)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
    }

    private func quickPathChip(_ label: String, path: String) -> some View {
        Button(label) {
            pathInput = path
            load(path: path)
        }
        .buttonStyle(.glass)
        .controlSize(.small)
    }

    private func filzaRow(_ item: FileItem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: item.opensAsFolder ? "folder.fill" : "doc.plaintext")
                .font(.title3)
                .foregroundStyle(item.opensAsFolder ? .blue : .orange)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.name)
                        .font(.system(.body, design: .default))
                        .lineLimit(1)

                    if item.isLink {
                        Image(systemName: "link")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 8) {
                    Text(item.modeString)
                    Text("\(item.uid):\(item.gid)")
                    if !item.opensAsFolder {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file))
                    }
                }
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func navigateToInput() {
        let normalized = bridge.normalizePath(pathInput)
        pathInput = normalized
        load(path: normalized)
    }

    private func load(path: String) {
        let result = bridge.grantAndList(path: path)
        activePath = result.resolvedPath
        pathInput = result.resolvedPath
        items = result.items
        statusBanner = result.statusText
    }
}
