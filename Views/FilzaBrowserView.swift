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

    @State private var newItemKind: NewItemKind? = nil
    @State private var newItemName = ""
    @State private var newItemInitialText = ""
    @State private var alertMessage = ""
    @State private var showAlert = false

    enum NewItemKind: Identifiable {
        case file
        case folder
        var id: String { self == .file ? "file" : "folder" }
    }

    init(startPath: String = "/private/var/mobile/Library") {
        let clean = startPath.hasPrefix("/var/") ? "/private" + startPath : startPath
        _pathInput = State(initialValue: clean)
        _activePath = State(initialValue: clean)
    }

    private var filteredItems: [FileItem] {
        guard !searchQuery.isEmpty else { return items }
        return items.filter { $0.name.localizedCaseInsensitiveContains(searchQuery) }
    }

    private var pathComponents: [(title: String, fullPath: String)] {
        let parts = activePath.split(separator: "/").map(String.init)
        var result: [(String, String)] = [("/", "/")]
        var running = ""
        for part in parts {
            running += "/" + part
            result.append((part, running))
        }
        return result
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            List {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "folder.badge.magnifyingglass")
                            .foregroundStyle(.orange)
                        TextField("var/mobile/Library", text: $pathInput)
                            .font(.system(.footnote, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit { navigateToInput() }

                        Button("Go") {
                            navigateToInput()
                        }
                        .buttonStyle(.glassProminent)
                        .controlSize(.small)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(Array(pathComponents.enumerated()), id: \.offset) { idx, crumb in
                                if idx > 0 {
                                    Image(systemName: "chevron.right")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                Button(crumb.title) {
                                    load(path: crumb.fullPath)
                                }
                                .font(.system(.caption, design: .monospaced))
                                .buttonStyle(.glass)
                                .controlSize(.mini)
                            }
                        }
                        .padding(.vertical, 2)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            quickPathChip("Library", path: "/private/var/mobile/Library")
                            quickPathChip("Preferences", path: "/private/var/mobile/Library/Preferences")
                            quickPathChip("Caches", path: "/private/var/mobile/Library/Caches")
                            quickPathChip("Mobile", path: "/private/var/mobile")
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text("Location")
                }

                if !statusBanner.isEmpty {
                    Section {
                        Text(statusBanner)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }

                if showIdentityCard && !bridge.identityInfo.isEmpty {
                    Section("Identity") {
                        Text(bridge.identityInfo)
                            .font(.system(.caption2, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }

                Section {
                    if filteredItems.isEmpty {
                        ContentUnavailableView(
                            "Empty or Restricted",
                            systemImage: "folder",
                            description: Text("No entries listed for \(activePath)")
                        )
                    } else {
                        ForEach(filteredItems) { item in
                            if item.opensAsFolder {
                                NavigationLink(value: item.path) {
                                    filzaRow(item)
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button(role: .destructive) {
                                        remove(item: item)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                            } else {
                                NavigationLink(destination: FileDetailView(item: item)) {
                                    filzaRow(item)
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button(role: .destructive) {
                                        remove(item: item)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("Contents")
                        Spacer()
                        Text("\(filteredItems.count) items")
                            .font(.system(.caption2, design: .monospaced))
                    }
                }
            }
            .listStyle(.insetGrouped)
            .contentMargins(.bottom, 86, for: .scrollContent)

            liquidGlassDock
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
        }
        .navigationTitle(folderTitle)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: String.self) { destinationPath in
            FilzaBrowserView(startPath: destinationPath)
        }
        .searchable(text: $searchQuery, prompt: "Filter items")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Button {
                        newItemName = ""
                        newItemInitialText = ""
                        newItemKind = .file
                    } label: {
                        Label("New File", systemImage: "doc.badge.plus")
                    }

                    Button {
                        newItemName = ""
                        newItemInitialText = ""
                        newItemKind = .folder
                    } label: {
                        Label("New Folder", systemImage: "folder.badge.plus")
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.glass)

                Button {
                    load(path: activePath)
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.glass)
            }
        }
        .sheet(item: $newItemKind) { kind in
            NavigationStack {
                Form {
                    Section(kind == .file ? "New File" : "New Folder") {
                        TextField(kind == .file ? "notes.txt" : "NewFolder", text: $newItemName)
                            .font(.system(.body, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    if kind == .file {
                        Section("Initial Content (Optional)") {
                            TextEditor(text: $newItemInitialText)
                                .font(.system(.footnote, design: .monospaced))
                                .frame(minHeight: 120)
                        }
                    }
                }
                .navigationTitle(kind == .file ? "Create File" : "Create Folder")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Cancel") { newItemKind = nil }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Create") {
                            create(kind: kind)
                            newItemKind = nil
                        }
                        .buttonStyle(.glassProminent)
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showConsole) {
            ShimConsoleSheet()
        }
        .alert("Filza Glass", isPresented: $showAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alertMessage)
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
                    newItemName = ""
                    newItemInitialText = ""
                    newItemKind = .file
                } label: {
                    Label("+ File", systemImage: "doc.badge.plus")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.glass)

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
            Image(systemName: item.systemIcon)
                .font(.title3)
                .foregroundStyle(item.opensAsFolder ? .blue : .orange)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(item.name)
                        .font(.system(.body, design: .default))
                        .lineLimit(1)

                    if item.isLink {
                        Image(systemName: "arrowshape.turn.up.right.fill")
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

                if item.isLink && !item.linkTarget.isEmpty {
                    Text("-> \(item.linkTarget)")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 3)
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

    private func create(kind: NewItemKind) {
        let res: Result<String, ShimError>
        switch kind {
        case .file:
            res = bridge.createFile(in: activePath, name: newItemName, initialContent: newItemInitialText)
        case .folder:
            res = bridge.createFolder(in: activePath, name: newItemName)
        }
        switch res {
        case .success:
            load(path: activePath)
        case .failure(let err):
            alertMessage = err.localizedDescription
            showAlert = true
        }
    }

    private func remove(item: FileItem) {
        switch bridge.deleteItem(at: item.path) {
        case .success:
            load(path: activePath)
        case .failure(let err):
            alertMessage = err.localizedDescription
            showAlert = true
        }
    }
}
