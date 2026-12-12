import SwiftUI
import UniformTypeIdentifiers

enum SortField: String, CaseIterable {
    case name = "Name"
    case date = "Date"
    case size = "Size"
}

struct AccessibleRootsView: View {
    @StateObject private var bridge = ShimBridge.shared
    @State private var sortField: SortField = .name
    @State private var ascending = true
    @State private var searchText = ""
    @State private var customPath = "/private/var/mobile/Library"
    @State private var showImporter = false
    @State private var showConsole = false
    @State private var alertMessage = ""
    @State private var showAlert = false

    private var filteredRoots: [AccessibleRoot] {
        let base = searchText.isEmpty
            ? ShimBridge.accessibleRoots
            : ShimBridge.accessibleRoots.filter {
                $0.title.localizedCaseInsensitiveContains(searchText) ||
                $0.path.localizedCaseInsensitiveContains(searchText)
            }
        return ascending ? base : base.reversed()
    }

    var body: some View {
        VStack(spacing: 0) {
            sortBar
                .padding(.horizontal)
                .padding(.vertical, 8)

            Divider()

            List {
                Section("Quick Jump") {
                    HStack(spacing: 8) {
                        TextField("var/mobile/Library", text: $customPath)
                            .font(.system(.footnote, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        NavigationLink("Open", value: bridge.normalizePath(customPath))
                            .buttonStyle(.glassProminent)
                            .controlSize(.small)
                    }
                }

                Section {
                    ForEach(filteredRoots) { root in
                        NavigationLink(value: root.path) {
                            HStack(spacing: 12) {
                                Image(systemName: root.iconName)
                                    .font(.title2)
                                    .foregroundStyle(.blue)
                                    .frame(width: 30)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(root.title)
                                        .font(.body)
                                    Text(root.path)
                                        .font(.system(.caption2, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                } header: {
                    Text("Accessible Roots")
                } footer: {
                    Text("/private/var/mobile • \(filteredRoots.count) root(s)")
                        .font(.system(.caption2, design: .monospaced))
                }
            }
            .listStyle(.plain)
            .navigationDestination(for: String.self) { target in
                FilzaBrowserView(startPath: target, sortField: sortField, ascending: ascending)
            }

            filzaBottomBar
        }
        .navigationTitle("Accessible Roots")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "Search roots")
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    let dest = bridge.normalizePath(customPath)
                    switch bridge.importExternalFile(from: url, into: dest) {
                    case .success(let savedPath):
                        alertMessage = "Imported to \(savedPath)"
                        showAlert = true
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
        .sheet(isPresented: $showConsole) {
            ShimConsoleSheet()
        }
        .alert("Filza", isPresented: $showAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alertMessage)
        }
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
                NavigationLink(value: "/private/var/mobile/Library") {
                    Image(systemName: "folder.badge.gearshape")
                }
                Spacer()
                Button {
                    bridge.refreshIdentity()
                    alertMessage = bridge.identityInfo.isEmpty ? "Identity ready" : bridge.identityInfo
                    showAlert = true
                } label: {
                    Image(systemName: "info.circle")
                }
                Spacer()
                NavigationLink(value: "/private/var/mobile") {
                    Image(systemName: "iphone")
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
}
