import SwiftUI

/// 同步设置：把当前照片的哪些设置带给其余所选照片。
struct SyncSheet: View {
    @Bindable var store: WorkspaceStore
    @State private var groups: Set<SyncGroup>
    @Environment(\.dismiss) private var dismiss

    init(store: WorkspaceStore) {
        self.store = store
        _groups = State(initialValue: store.syncGroups)
    }

    private var others: Int { max(store.targets.count - 1, 0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("同步设置").font(.title2.weight(.semibold))
            Text("从 \(store.current?.imported.name ?? "当前照片") 同步到另外 \(others) 张")
                .font(.callout).foregroundStyle(.secondary).padding(.top, 4)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(SyncGroup.allCases.enumerated()), id: \.element) { index, group in
                    if index > 0 { Divider().padding(.leading, 40) }
                    row(group)
                }
            }
            .background(Color(white: 0.19), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(ToolAccent.idleBorder))
            .padding(.top, 16)
            HStack(spacing: 8) {
                Button("全选") { groups = Set(SyncGroup.allCases) }
                Button("全部不选") { groups = [] }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("同步") { store.synchronize(groups); dismiss() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(groups.isEmpty || others == 0)
            }.padding(.top, 18)
        }.padding(26).frame(width: 500)
    }

    private func row(_ group: SyncGroup) -> some View {
        Toggle(isOn: Binding(get: { groups.contains(group) },
                             set: { if $0 { groups.insert(group) } else { groups.remove(group) } })) {
            VStack(alignment: .leading, spacing: 1) {
                Text(group.title).font(.body.weight(.medium))
                Text(group.detail).font(.callout).foregroundStyle(.secondary)
            }.padding(.leading, 6)
        }
        .toggleStyle(.checkbox).padding(.horizontal, 14).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
    }
}
