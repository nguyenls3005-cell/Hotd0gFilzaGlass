import SwiftUI
import UniformTypeIdentifiers

struct FilzaBrowserView: View {
    @StateObject private var bridge = ShimBridge.shared

    @State private var pathInput: String
    @State private var activePath: String
    @State private var items: [FileItem] = []
    @State private var statusLine = ""
    @State private var searchQuery = ""
    @State private var sortField: SortField
    @State private var ascending: Bool

    @State private var showImporter = false
    @State private var showConsole = false
    @State private var shareURL: URL? = nil
    @State private var showShareSheet = false
    @State private var infoTarget: FileItem? = nil
    @State private var renameTarget: FileItem? = nil
    @State private var renameDraft = ""
    @State private var alertMessage = ""
    @State private var showAlert = false

    init(startPath: String = "/private/var/mobile/Library", sortField: SortField = .name, ascending: Bool = true) {
        let clean = startPath.hasPrefix("/var/") ? "/private" + startPath : startPath
        _pathInput = State(initialValue: clean)
        _activePath = State(initialValue: clean)
        _sortField = State(initialValue: sortField)
        _ascending = State(initialValue: ascending)
    }

    private var sortedAndFilteredItems: [FileItem] {
        let filtered = searchQuery.isEmpty
            ? items
            : items.filter { $0.name.localizedCaseInsensitiveContains(searchQuery) }

        return filtered.sorted { lhs, rhs in
            if lhs.opensAsFolder != rhs.opensAsFolder {
                return lhs.opensAsFolder
            }
            let cmp: Bool
            switch sortField {
            case .name:
                cmp = lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            case .date:
                cmp = lhs.mtime < rhs.mtime
            case .size:
                cmp = lhs.size < rhs.size
            }
            return ascending ? cmp : !cmp
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("var/mobile/Library", text: $pathInput)
                    .font(.system(.caption, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { navigateInput() }

                Button("Go") {
                    navigateInput()
                }
                .buttonStyle(.glassProminent)
                .controlSize(.small)
            }
            .padding(.horizontal)
            .padding(.vertical, 6)

            sortBar
                .padding(.horizontal)
                .padding(.vertical, 6)

            if let clip = bridge.clipboard {
                HStack(spacing: 10) {
                    Image(systemName: clip.operation == .copy ? "doc.on.doc" : "arrow.right.doc.on.clipboard")
                        .foregroundStyle(.blue)
                    Text("\(clip.operation == .copy ? "Copy" : "Move"): \(clip.name)")
                        .font(.system(.caption, design: .monospaced))
                        .lineLimit(1)
                    Spacer()
                    Button("Paste") {
                        pasteHere()
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.mini)

                    Button("Clear") {
                        bridge.clipboard = nil
                    }
                    .buttonStyle(.glass)
                    .controlSize(.mini)
                }
                .padding(.horizontal)
                .padding(.vertical, 6)
            }

            Divider()

            List {
                if sortedAndFilteredItems.isEmpty {
                    ContentUnavailableView(
                        "Empty or Restricted",
                        systemImage: "folder",
                        description: Text(statusLine.isEmpty ? "No entries in \(activePath)" : statusLine)
                    )
                } else {
                    ForEach(sortedAndFilteredItems) { item in
                        if item.opensAsFolder {
                            NavigationLink(value: item.path) {
                                filzaRow(item)
                            }
                            .contextMenu { itemContextMenu(for: item) }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    deleteEntry(item)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        } else {
                            NavigationLink(destination: FileDetailView(item: item)) {
                                filzaRow(item)
                            }
                            .contextMenu { itemContextMenu(for: item) }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    deleteEntry(item)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .navigationDestination(for: String.self) { target in
                FilzaBrowserView(startPath: target, sortField: sortField, ascending: ascending)
            }

            filzaBottomBar
        }
        .navigationTitle(currentFolderTitle)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchQuery, prompt: "Filter")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showImporter = true
                } label: {
                    Image(systemName: "square.and.arrow.down")
                }
                .buttonStyle(.glass)

                Button {
                    reloadCurrent()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.glass)
            }
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    switch bridge.importExternalFile(from: url, into: activePath) {
                    case .success:
                        reloadCurrent()
                    case .failure(let err):
                        alertMessage = err.localizedDescription
                        showAlert = true
                    }
                }
            case .failure(let err):
                alertMessage = err.localizedDescription
                showAlert = true
            }
        }
        .sheet(isPresented: $showShareSheet) {
            if let url = shareURL {
                ShareActivityView(activityItems: [url])
            }
        }
        .sheet(item: $infoTarget) { entry in
            ItemInfoSheet(item: entry)
        }
        .sheet(item: $renameTarget) { entry in
            NavigationStack {
                Form {
                    Section("New Name") {
                        TextField("Name", text: $renameDraft)
                            .font(.system(.body, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }
                .navigationTitle("Rename")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Cancel") { renameTarget = nil }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Save") {
                            switch bridge.renameItem(item: entry, newName: renameDraft) {
                            case .success:
                                renameTarget = nil
                                reloadCurrent()
                            case .failure(let err):
                                alertMessage = err.localizedDescription
                                showAlert = true
                            }
                        }
                        .buttonStyle(.glassProminent)
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $showConsole) {
            ShimConsoleSheet()
        }
        .alert("Filza", isPresented: $showAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alertMessage)
        }
        .onAppear {
            reloadCurrent()
        }
    }

    @ViewBuilder
    private func itemContextMenu(for item: FileItem) -> some View {
        Button {
            exportAndShare(item: item)
        } label: {
            Label("Share", systemImage: "square.and.arrow.up")
        }

        Button {
            exportAndShare(item: item)
        } label: {
            Label("Export", systemImage: "arrow.up.doc")
        }

        Divider()

        Button {
            bridge.stageClipboard(item: item, operation: .copy)
        } label: {
            Label("Copy", systemImage: "doc.on.doc")
        }

        Button {
            bridge.stageClipboard(item: item, operation: .move)
        } label: {
            Label("Move", systemImage: "arrow.right.doc.on.clipboard")
        }

        Button {
            renameDraft = item.name
            renameTarget = item
        } label: {
            Label("Rename", systemImage: "pencil")
        }

        Button {
            infoTarget = item
        } label: {
            Label("Info", systemImage: "info.circle")
        }

        Divider()

        Button(role: .destructive) {
            deleteEntry(item)
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    private var currentFolderTitle: String {
        let last = activePath.split(separator: "/").last.map(String.init)
        return (last?.isEmpty == false) ? last! : "/"
    }

    private var sortBar: some View {
        HStack {
            ForEach(SortField.allCases, id: \.self) { field in
                Button {
                    if sortField == field {
                        ascending.toggle()
                    } else {
                        sortField = field
                        ascending = true
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(field.rawValue)
                        Image(systemName: sortField == field && !ascending ? "chevron.down" : "chevron.up")
                            .font(.caption2)
                    }
                    .font(.caption)
                    .foregroundStyle(sortField == field ? .blue : .secondary)
                }
                .buttonStyle(.plain)
                if field != .size { Spacer() }
            }
        }
    }

    private var filzaBottomBar: some View {
        GlassEffectContainer(spacing: 12) {
            HStack {
                Button {
                    showImporter = true
                } label: {
                    Image(systemName: "square.and.arrow.down")
                }
                Spacer()
                Button {
                    showConsole = true
                } label: {
                    Image(systemName: "terminal")
                }
                Spacer()
                if bridge.clipboard != nil {
                    Button {
                        pasteHere()
                    } label: {
                        Image(systemName: "doc.on.clipboard")
                    }
                    Spacer()
                }
                Button {
                    reloadCurrent()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                Spacer()
                Button {
                    let target = bridge.normalizePath("/private/var/mobile/Library")
                    pathInput = target
                    load(path: target)
                } label: {
                    Image(systemName: "folder.badge.gearshape")
                }
            }
            .font(.title3)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .glassEffect(.regular.interactive(), in: .capsule)
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
        }
    }

    private func filzaRow(_ item: FileItem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: item.systemIcon)
                .font(.title2)
                .foregroundStyle(item.opensAsFolder ? .blue : .orange)
                .frame(width: 30)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.body)
                    .lineLimit(1)

                HStack(spacing: 8) {
                    Text(item.modeString)
                    if !item.opensAsFolder {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file))
                    }
                }
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                infoTarget = item
            } label: {
                Image(systemName: "info.circle")
                    .foregroundStyle(.blue)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 3)
    }

    private func navigateInput() {
        let clean = bridge.normalizePath(pathInput)
        pathInput = clean
        load(path: clean)
    }

    private func reloadCurrent() {
        load(path: activePath)
    }

    private func load(path: String) {
        let res = bridge.grantAndList(path: path)
        activePath = res.resolvedPath
        pathInput = res.resolvedPath
        items = res.items
        statusLine = res.statusText
    }

    private func pasteHere() {
        switch bridge.pasteClipboard(into: activePath) {
        case .success:
            reloadCurrent()
        case .failure(let err):
            alertMessage = err.localizedDescription
            showAlert = true
        }
    }

    private func exportAndShare(item: FileItem) {
        switch bridge.exportItemToTemp(item: item) {
        case .success(let url):
            shareURL = url
            showShareSheet = true
        case .failure(let err):
            alertMessage = err.localizedDescription
            showAlert = true
        }
    }

    private func deleteEntry(_ item: FileItem) {
        switch bridge.deleteItem(at: item.path) {
        case .success:
            reloadCurrent()
        case .failure(let err):
            alertMessage = err.localizedDescription
            showAlert = true
        }
    }
}

struct ShareActivityView: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
