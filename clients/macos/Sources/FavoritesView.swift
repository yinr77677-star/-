import SwiftUI

struct FavoritesSheet: View {
    @ObservedObject var m: BridgeModel
    var body: some View {
        FavoritesView(savedIDs:m.favoriteIDs, contacts:m.contacts, loading:m.contactsLoading,
                      loadError:m.contactsError, saveError:m.favoriteSaveError,
                      reload:m.reloadContacts, cancel:m.closeFavorites, save:m.saveFavorites)
            .interactiveDismissDisabled()
    }
}

// The sheet owns its selection. Refreshing or searching must never overwrite
// local edits or silently drop a saved ID missing from the current address book.
struct FavoritesDraft {
    let original: Set<Int64>
    private(set) var selected: Set<Int64>
    var query = ""
    var selectedOnly = false
    var changed: Bool { selected != original }
    var atLimit: Bool { selected.count >= BridgeModel.favoriteLimit }

    func hasUnavailableAdditions(_ contacts: [FavoriteContact]) -> Bool {
        !selected.subtracting(original).isSubset(of:Set(contacts.map(\.id)))
    }

    init(_ ids: Set<Int64>) {
        original = ids
        selected = ids
    }

    mutating func set(_ id: Int64, on: Bool) {
        if !on { selected.remove(id) }
        else if !atLimit { selected.insert(id) }
    }

    mutating func clear() {
        selected.removeAll()
        selectedOnly = false
        query = ""
    }

    struct Row: Identifiable {
        let id: Int64
        let name: String
        let suffix: String?
        let missing: Bool
    }

    func rows(_ contacts: [FavoriteContact]) -> [Row] {
        var known = Set<Int64>()
        let names = contacts.compactMap { contact -> FavoriteContact? in
            guard known.insert(contact.id).inserted else { return nil }
            let name = contact.name.split(whereSeparator: { $0.isWhitespace }).joined(separator:" ")
            return FavoriteContact(id:contact.id, name:name.isEmpty ? "未命名联系人" : name)
        }
        let missing = original.union(selected).subtracting(known).sorted().map {
            FavoriteContact(id:$0, name:"未列出的联系人")
        }
        let all = missing + names
        let groups = Dictionary(grouping:all) {
            $0.name.folding(options:[.caseInsensitive, .diacriticInsensitive, .widthInsensitive],locale:.current)
        }
        // Only show shortened IDs for missing and ambiguous names. In the rare
        // case of the same last four digits, add enough digits to tell them apart.
        var suffixes: [Int64:String] = [:]
        for group in groups.values where group.count > 1 || !known.contains(group[0].id) || group[0].name == "未命名联系人" {
            let numbers = group.map { String($0.id) }
            var length = 4
            while length < 19 && Set(numbers.map { $0.suffix(length) }).count < numbers.count { length += 1 }
            for (item, number) in zip(group,numbers) { suffixes[item.id] = String(number.suffix(length)) }
        }
        let term = query.trimmingCharacters(in:.whitespacesAndNewlines)
        return all.compactMap { item in
            guard !selectedOnly || selected.contains(item.id) else { return nil }
            let suffix = suffixes[item.id]
            guard term.isEmpty || item.name.localizedStandardContains(term) || suffix?.contains(term) == true else { return nil }
            return Row(id:item.id, name:item.name, suffix:suffix, missing:!known.contains(item.id))
        }
    }
}

struct FavoritesView: View {
    static let size = CGSize(width:660, height:510)
    @State private var draft: FavoritesDraft
    let contacts: [FavoriteContact]
    let loading: Bool
    let loadError: String
    let saveError: String
    let reload: () -> Void
    let cancel: () -> Void
    let save: (Set<Int64>) -> Void

    init(savedIDs: Set<Int64>, contacts: [FavoriteContact], loading: Bool, loadError: String,
         saveError: String, reload: @escaping () -> Void, cancel: @escaping () -> Void,
         save: @escaping (Set<Int64>) -> Void) {
        _draft = State(initialValue:FavoritesDraft(savedIDs))
        self.contacts = contacts
        self.loading = loading
        self.loadError = loadError
        self.saveError = saveError
        self.reload = reload
        self.cancel = cancel
        self.save = save
    }

    private var header: some View {
        HStack(spacing:12) {
            Image(systemName:"star.fill").font(.system(size:20)).foregroundStyle(.orange)
                .frame(width:40,height:40).background(Color.orange.opacity(0.13),in:RoundedRectangle(cornerRadius:12))
                .accessibilityHidden(true)
            VStack(alignment:.leading,spacing:3) {
                Text("特别关注").font(.system(size:20,weight:.bold))
                Text("勾选 Telegram 联系人。对方在私聊或群聊发言时，你会收到星标提醒。")
                    .font(.system(size:12)).foregroundStyle(.secondary)
            }
            Spacer()
            Button(action:reload) { Label("刷新",systemImage:"arrow.clockwise") }
                .buttonStyle(QuietButton()).disabled(loading).help("重新加载通讯录，保留已选联系人")
        }
    }

    private func example(_ title: String, _ message: String, _ color: Color) -> some View {
        HStack(spacing:12) {
            Text(title).font(.system(size:12)).foregroundStyle(.secondary)
            Text(message).font(.system(size:14,weight:.medium))
        }.frame(maxWidth:.infinity).frame(height:42)
            .background(color.opacity(0.10),in:RoundedRectangle(cornerRadius:10))
    }

    private var filters: some View {
        HStack(spacing:14) {
            HStack(spacing:7) {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("搜索联系人",text:$draft.query)
                    .textFieldStyle(.plain).disableAutocorrection(true).privacySensitive()
                if !draft.query.isEmpty {
                    Button { draft.query = "" } label: {
                        Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)
                    }.buttonStyle(.plain).accessibilityLabel("清除搜索")
                }
            }.padding(.horizontal,11).frame(height:32)
                .background(Color.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:8))
            Picker("筛选联系人",selection:$draft.selectedOnly) {
                Text("全部").tag(false)
                Text("已选 \(draft.selected.count)").tag(true)
            }.labelsHidden().pickerStyle(.segmented).frame(width:185)
        }
    }

    private func row(_ item: FavoritesDraft.Row) -> some View {
        let checked = draft.selected.contains(item.id)
        return Toggle(isOn:Binding(get:{ draft.selected.contains(item.id) },
                                   set:{ draft.set(item.id,on:$0) })) {
            HStack(spacing:9) {
                Text(verbatim:item.name).font(.system(size:13,weight:.medium))
                    .lineLimit(1).truncationMode(.middle).privacySensitive()
                if let suffix = item.suffix {
                    Text("ID 尾号 \(suffix)").font(.system(size:12)).monospacedDigit()
                        .foregroundStyle(.secondary).fixedSize().privacySensitive()
                }
                Spacer()
                if item.missing {
                    Text(loadError.isEmpty ? "不在当前通讯录" : "暂时无法核实").font(.system(size:12)).foregroundStyle(.secondary)
                }
                if checked { Image(systemName:"star.fill").foregroundStyle(.orange).accessibilityHidden(true) }
            }.contentShape(Rectangle())
        }
        .toggleStyle(.checkbox).disabled(!checked && draft.atLimit)
        .padding(.horizontal,15).frame(height:38)
        .background(checked ? Color.orange.opacity(0.055) : .clear)
    }

    private var emptyText: String {
        if !draft.query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { return "没有找到匹配的联系人" }
        if draft.selectedOnly { return "尚未选择联系人" }
        return loadError.isEmpty ? "Telegram 通讯录中暂无联系人" : "暂时无法加载联系人"
    }

    private var list: some View {
        VStack(spacing:0) {
            if loading {
                HStack(spacing:9) {
                    ProgressView().controlSize(.small)
                    Text("正在加载联系人…")
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                if !loadError.isEmpty {
                    HStack(spacing:9) {
                        Feedback(text:loadError)
                        Spacer()
                        Button("重试",action:reload).buttonStyle(.link)
                    }.padding(.horizontal,15).padding(.vertical,8)
                    Divider()
                }
                let entries = draft.rows(contacts)
                if entries.isEmpty {
                    Text(emptyText).font(.system(size:13)).foregroundStyle(.secondary)
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing:0) {
                            ForEach(entries) { item in
                                row(item)
                                if item.id != entries.last?.id { Divider().padding(.leading,15) }
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(Color(nsColor:.controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius:12))
        .overlay(RoundedRectangle(cornerRadius:12).stroke(Color.secondary.opacity(0.18)).allowsHitTesting(false))
    }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            header
            HStack(spacing:12) {
                example("普通消息", ReminderPrivacy.regular, .accentColor)
                example("特别关注", ReminderPrivacy.favorite, .orange)
            }
            filters
            list
            VStack(alignment:.leading,spacing:4) {
                Label("提醒不显示姓名或正文。" + ReminderPrivacy.priority,systemImage:"lock.shield")
                Text("从通讯录移除后仍会收到星标提醒，请在此取消勾选并保存。")
            }.font(.system(size:12)).foregroundStyle(.secondary)
            HStack(spacing:12) {
                let unavailable = !loading && draft.hasUnavailableAdditions(contacts)
                Button("清空已选") { draft.clear() }.buttonStyle(.link).disabled(draft.selected.isEmpty)
                if unavailable { Feedback(text:"新增联系人不在列表中，请刷新或取消勾选。") }
                else if !saveError.isEmpty { Feedback(text:saveError) }
                else if draft.atLimit { Feedback(text:"最多选择 \(BridgeModel.favoriteLimit) 位联系人。") }
                Spacer()
                Button("取消",action:cancel).buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
                Button("保存") { save(draft.selected) }.buttonStyle(ActionStyle(small:true))
                    .keyboardShortcut(.defaultAction).disabled(!draft.changed || loading || unavailable)
            }
        }.padding(.horizontal,24).padding(.vertical,20)
            .frame(width:Self.size.width,height:Self.size.height)
            .background(Color(nsColor:.windowBackgroundColor))
    }
}
