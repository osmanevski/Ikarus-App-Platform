import SwiftUI

// v1.4 — Koleksiyon kaydı ekle / düzenle / sil. Asıl kaynak vault dosyaları;
// sunucu düzenlemeyi kuyruğa alır, birkaç dakika içinde vault'a yayımlar.

public extension AppModel {
    /// Kaydedildiyse true. Koleksiyon ekranları `collectionsVersion` ile yenilenir.
    @MainActor func saveItem(_ key: String, ref: String?, _ edit: CollectionItemEdit) async -> Bool {
        guard let api else { banner = APIError.notConfigured.localizedDescription; return false }
        do {
            if let ref { _ = try await api.patchItem(key, ref: ref, edit) }
            else { _ = try await api.createItem(key, edit) }
            collectionsVersion += 1
            banner = ref == nil ? "Kayıt eklendi" : "Kayıt güncellendi"
            return true
        } catch {
            banner = "Kaydedilemedi: \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
            return false
        }
    }

    @MainActor func deleteItem(_ key: String, _ item: NoteItem) async {
        guard let api else { return }
        do {
            try await api.deleteItem(key, ref: item.ref)
            collectionsVersion += 1
            banner = "\(item.title) silindi"
            bannerUndo = { [weak self] in
                _ = try? await api.restoreItem(key, ref: item.ref)
                self?.collectionsVersion += 1
            }
        } catch {
            banner = "Silinemedi: \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
        }
    }
}

/// Düzenleme sayfasını açmak için: yeni kayıt (ref nil) ya da var olan.
struct ItemEditTarget: Identifiable, Hashable {
    var ref: String?
    var id: String { ref ?? "yeni" }
}

struct CollectionItemEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var key: String
    var label: String
    var schema: [FieldSchema]
    var ref: String?

    @State private var title = ""
    @State private var values: [String: FieldValue] = [:]
    @State private var bodyMd = ""
    @State private var original: (title: String, data: [String: FieldValue], body: String)?
    @State private var loading = false
    @State private var saving = false
    @State private var loadError: String?
    @State private var askingDiscard = false
    @FocusState private var titleFocused: Bool

    /// Yeni kayıtta herhangi bir alan doluysa; var olanda yüklenmiş hâlden fark varsa.
    var isDirty: Bool {
        if loading { return false }
        if ref == nil {
            return !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || values.values.contains { !$0.isEmpty }
                || !bodyMd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return original != nil && !edit.isEmpty
    }
    func save() {
        saving = true
        let e = edit
        Task {
            if await model.saveItem(key, ref: ref, e) { dismiss() }
            saving = false
        }
    }

    var edit: CollectionItemEdit {
        CollectionItemEdit.diff(title: title, data: values, body: bodyMd, from: original)
    }
    var canSave: Bool {
        !saving && !loading && !title.trimmingCharacters(in: .whitespaces).isEmpty && !edit.isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                if let loadError {
                    Section { Label(loadError, systemImage: "exclamationmark.circle").foregroundStyle(Theme.ink) }
                        .formRowBackground()
                }
                Section {
                    TextField("Ad", text: $title, axis: .vertical)
                        .font(Theme.noteTitle)
                        .focused($titleFocused)
                }
                .formRowBackground()
                Section {
                    ForEach(schema) { f in fieldRow(f) }
                }
                .formRowBackground()
                Section("Not") {
                    TextEditor(text: $bodyMd)
                        .frame(minHeight: 120)
                        .font(Theme.journal)
                        .scrollContentBackground(.hidden)
                }
                .formRowBackground()
            }
            .sheetBackground()
            .disabled(loading)
            .overlay { if loading { ProgressView() } }
            .navigationTitle(ref == nil ? "Yeni kayıt" : "Kaydı düzenle")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Vazgeç") { if isDirty { askingDiscard = true } else { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") { save() }
                        .disabled(!canSave)
                }
            }
            .discardGuard(isDirty: isDirty, asking: $askingDiscard,
                          onSave: canSave ? { save() } : nil, onDiscard: { dismiss() })
            .task { await load() }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 520)
        #endif
        .sheetChrome()
    }

    func load() async {
        guard let ref else { titleFocused = true; return }
        guard let api = model.api else { return }
        loading = true
        defer { loading = false }
        do {
            let n = try await api.note(ref: ref)
            let data = n.data ?? [:]
            title = n.title; values = data; bodyMd = n.bodyMd
            original = (n.title, data, n.bodyMd)
        } catch {
            loadError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: Alanlar

    func binding(_ k: String) -> Binding<String> {
        Binding(get: { values[k]?.text ?? "" },
                set: { values[k] = $0.isEmpty ? .null : .text($0) })
    }

    @ViewBuilder func fieldRow(_ f: FieldSchema) -> some View {
        switch f.type {
        case .text:
            LabeledContent(f.label) {
                TextField(f.label, text: binding(f.key), axis: .vertical).multilineTextAlignment(.trailing)
            }
        case .number:
            LabeledContent(f.label) {
                TextField("—", text: Binding(
                    get: { values[f.key]?.text ?? "" },
                    set: { s in
                        let t = s.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
                        values[f.key] = t.isEmpty ? .null : (Double(t).map { .number($0) } ?? .text(s))
                    }))
                    .multilineTextAlignment(.trailing)
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
            }
        case .select:
            SelectField(label: f.label, options: f.options, value: binding(f.key))
        case .multi:
            MultiField(label: f.label, options: f.options, values: Binding(
                get: { values[f.key]?.list ?? [] },
                set: { values[f.key] = $0.isEmpty ? .null : .list($0) }))
        case .date:
            DateField(label: f.label, value: binding(f.key))
        }
    }
}

/// Tek seçim: listeden seç ya da yeni değer yaz.
struct SelectField: View {
    var label: String
    var options: [String]
    @Binding var value: String
    @State private var custom = false

    var body: some View {
        LabeledContent(label) {
            if custom {
                TextField("Yeni değer", text: $value).multilineTextAlignment(.trailing)
                    .onSubmit { custom = false }
            } else {
                Menu {
                    Button("—") { value = "" }
                    ForEach(options, id: \.self) { o in
                        Button { value = o } label: {
                            if o == value { Label(o, systemImage: "checkmark") } else { Text(o) }
                        }
                    }
                    Divider()
                    Button("Yeni değer…", systemImage: "plus") { custom = true }
                } label: {
                    Text(value.isEmpty ? "—" : value).foregroundStyle(value.isEmpty ? Theme.inkFaint : Theme.accent)
                }
            }
        }
    }
}

/// Çoklu seçim: çiplere dokunarak aç/kapa; listede olmayanı yazarak ekle.
struct MultiField: View {
    var label: String
    var options: [String]
    @Binding var values: [String]
    @State private var adding = ""

    var all: [String] { options + values.filter { !options.contains($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Text(label).font(Theme.ui)
            FlowLayout(spacing: Theme.Space.xs) {
                ForEach(all, id: \.self) { o in
                    let on = values.contains(o)
                    Button {
                        if on { values.removeAll { $0 == o } } else { values.append(o) }
                    } label: { Chip(text: o, accent: on, symbol: on ? "checkmark" : nil) }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            HStack {
                TextField("Ekle", text: $adding).onSubmit(add)
                if !adding.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button("Ekle", action: add)
                }
            }
            .font(Theme.meta)
        }
        .padding(.vertical, Theme.Space.xs)
    }

    func add() {
        let t = adding.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty, !values.contains(t) { values.append(t) }
        adding = ""
    }
}

/// İsteğe bağlı tarih: boşsa "Tarih ekle", doluysa seçici + temizle.
struct DateField: View {
    var label: String
    @Binding var value: String

    static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Europe/Istanbul")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    var body: some View {
        if let d = Self.fmt.date(from: value) {
            HStack {
                DatePicker(label, selection: Binding(get: { d }, set: { value = Self.fmt.string(from: $0) }),
                           displayedComponents: .date)
                    .environment(\.locale, Locale(identifier: "tr_TR"))
                Button { value = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.inkFaint) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(label) temizle")
            }
        } else {
            LabeledContent(label) {
                Button("Tarih ekle") { value = Self.fmt.string(from: Date()) }
            }
        }
    }
}
