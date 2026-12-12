import SwiftUI

struct ItemInfoSheet: View {
    let item: FileItem
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Attributes") {
                    LabeledContent("Name", value: item.name)
                    LabeledContent("Path", value: item.path)
                    LabeledContent("Permissions", value: item.modeString)
                    LabeledContent("Owner", value: "\(item.uid):\(item.gid)")
                    LabeledContent("Size", value: "\(item.size) B")
                    if item.isLink {
                        LabeledContent("Symlink Target", value: item.linkTarget)
                    }
                }
            }
            .navigationTitle("Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .buttonStyle(.glassProminent)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
