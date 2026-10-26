import SwiftUI
import ThermalProbeCore

@MainActor final class PaletteStore: ObservableObject {
    static let shared = PaletteStore()
    @Published private(set) var collection: ThermalPaletteCollection
    private let defaults: UserDefaults
    private let key = "thermalPaletteCollection"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if ProcessInfo.processInfo.arguments.contains("--demo") && ProcessInfo.processInfo.arguments.contains("--demo-reset-palettes") {
            defaults.removeObject(forKey: key)
            defaults.removeObject(forKey: "palette")
        }
        if let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode(ThermalPaletteCollection.self, from: data) {
            collection = saved
        } else {
            let previous = ThermalPalette(rawValue: defaults.string(forKey: "palette") ?? "") ?? .iron
            collection = ThermalPaletteCollection(selected: previous)
        }
    }
    private func update(_ edit: (inout ThermalPaletteCollection) -> Void) {
        var next = collection
        edit(&next)
        guard next != collection, let data = try? JSONEncoder().encode(next) else { return }
        defaults.set(data, forKey: key)
        collection = next
    }
    func select(_ id: String) { update { $0.select(id) } }
    func append(_ palette: ThermalPalette) { update { $0.append(palette) } }
    func replace(_ palette: ThermalPalette) { update { $0.replace(palette) } }
    func remove(_ id: String) { update { $0.remove(id) } }
    func move(from offsets: IndexSet, to destination: Int) {
        update { collection in
            var ids = collection.palettes.map(\.id)
            ids.move(fromOffsets: offsets, toOffset: destination)
            collection.reorder(ids)
        }
    }
}

struct PaletteGradient: View {
    let stops: [UInt32]
    var body: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(LinearGradient(colors: stops.map(Color.init(rgb:)), startPoint: .leading, endPoint: .trailing))
    }
}

struct PaletteManager: View {
    @ObservedObject var store: PaletteStore
    @Environment(\.dismiss) private var dismiss
    @State private var adding = false
    @State private var cloning: ThermalPalette?
    @State private var editing: ThermalPalette?
    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(store.collection.palettes) { palette in
                        HStack {
                            PaletteGradient(stops: palette.stops).frame(width: 64, height: 28)
                            Text(palette.name)
                            Spacer()
                            if palette.id == store.collection.selectedID {
                                Image(systemName: "checkmark").foregroundStyle(.tint)
                            }
                            if palette.isCustom {
                                Button("Edit", systemImage: "pencil") { editing = palette }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("Edit \(palette.name)")
                            } else {
                                Button("Clone", systemImage: "square.on.square") { cloning = palette }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("Clone \(palette.name)")
                            }
                        }.accessibilityElement(children: .contain)
                            .accessibilityLabel(palette.name)
                            .accessibilityValue(palette.id == store.collection.selectedID ? "Selected" : "")
                            .deleteDisabled(!palette.isCustom)
                    }
                    .onMove(perform: store.move)
                    .onDelete { offsets in
                        let ids = offsets.map { store.collection.palettes[$0].id }
                        for id in ids { store.remove(id) }
                    }
                } footer: {
                    Text("Drag the handles to reorder. Default palettes cannot be deleted. Clone a default to customize its colors. Your last selection is used when you reopen the camera.")
                }
                Section {
                    Button("Add palette", systemImage: "plus") { adding = true }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Palettes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $adding) { PaletteCreator(store: store) }
            .sheet(item: $cloning) { PaletteCreator(store: store, source: $0) }
            .sheet(item: $editing) { PaletteCreator(store: store, editing: $0) }
        }
    }
}

struct PaletteCreator: View {
    @ObservedObject var store: PaletteStore
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @FocusState private var editingName: Bool
    @State private var colors: [PaletteColor]
    private let isClone: Bool
    private let original: ThermalPalette?

    init(store: PaletteStore, source: ThermalPalette? = nil, editing: ThermalPalette? = nil) {
        self.store = store
        original = editing
        isClone = source != nil
        _name = State(initialValue: editing?.name ?? source.map { "\($0.name) copy" } ?? "")
        _colors = State(initialValue: (editing?.stops ?? source?.stops ?? [0x080f2b, 0xffb64c, 0xfff5d1]).map { PaletteColor(rgb: $0) })
    }
    private var stops: [UInt32] { colors.map(\.rgb) }
    private var palette: ThermalPalette? {
        if let original { return original.edited(name: name, stops: stops) }
        return ThermalPalette(name: name, stops: stops)
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField("Palette name", text: $name).accessibilityIdentifier("paletteName")
                            .focused($editingName).submitLabel(.done)
                            .onSubmit { editingName = false }
                        if editingName, !name.isEmpty {
                            Button { name = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                                .buttonStyle(.borderless).accessibilityLabel("Clear palette name")
                                .accessibilityIdentifier("paletteNameClear")
                        }
                    }
                }
                Section {
                    PaletteGradient(stops: stops).frame(height: 56)
                        .accessibilityLabel("Palette preview, cold to hot")
                    HStack { Text("Cold"); Spacer(); Text("Hot") }.font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    ForEach($colors) { $stop in
                        HStack {
                            ColorPicker("Color \((colors.firstIndex(where: { $0.id == stop.id }) ?? 0) + 1)",
                                        selection: Binding(get: { Color(rgb: stop.rgb) }, set: { color in
                                var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
                                if UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
                                    func byte(_ value: CGFloat) -> UInt32 { UInt32((min(1, max(0, value)) * 255).rounded()) }
                                    stop.rgb = byte(red) << 16 | byte(green) << 8 | byte(blue)
                                }
                            }), supportsOpacity: false)
                            Button(role: .destructive) { colors.removeAll { $0.id == stop.id } } label: {
                                Image(systemName: "minus.circle.fill")
                            }.buttonStyle(.borderless).disabled(colors.count <= 2)
                                .accessibilityLabel("Remove color \((colors.firstIndex(where: { $0.id == stop.id }) ?? 0) + 1)")
                        }
                    }
                    .onMove { colors.move(fromOffsets: $0, toOffset: $1) }
                    Button("Add color", systemImage: "plus") { colors.append(PaletteColor(rgb: 0xffffff)) }
                        .disabled(colors.count >= 12)
                    Button("Reverse colors", systemImage: "arrow.left.arrow.right") { colors.reverse() }
                } header: { Text("Colors") } footer: {
                    Text("Choose 2–12 colors, ordered from cold to hot. Drag the handles to move colors.")
                }
            }
            .environment(\.editMode, .constant(.active))
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(original != nil ? "Edit Palette" : isClone ? "Clone Palette" : "New Palette")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let palette {
                            if original != nil { store.replace(palette) }
                            else { store.append(palette) }
                            dismiss()
                        }
                    }.disabled(palette == nil).accessibilityIdentifier("savePalette")
                }
            }
        }
    }
}

private struct PaletteColor: Identifiable {
    let id = UUID()
    var rgb: UInt32
}

/// Keep a presented palette menu stable while the surrounding preview updates.
struct PaletteSelectionMenu: UIViewRepresentable {
    @Binding var selection: ThermalPalette
    let palettes: [ThermalPalette]
    let identifier: String

    final class Coordinator {
        var selection: Binding<ThermalPalette>
        var displayed: ThermalPalette?
        var palettes: [ThermalPalette] = []
        init(selection: Binding<ThermalPalette>) { self.selection = selection }
    }
    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }
    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        button.showsMenuAsPrimaryAction = true
        button.accessibilityLabel = "Palette"
        button.accessibilityIdentifier = identifier
        return button
    }
    func updateUIView(_ button: UIButton, context: Context) {
        let coordinator = context.coordinator
        coordinator.selection = $selection
        guard coordinator.displayed != selection || coordinator.palettes != palettes else { return }
        coordinator.displayed = selection; coordinator.palettes = palettes
        var configuration = UIButton.Configuration.plain()
        configuration.title = selection.name
        configuration.image = UIImage(systemName: "chevron.up.chevron.down")
        configuration.imagePlacement = .trailing; configuration.imagePadding = 6
        configuration.contentInsets = .zero
        configuration.titleLineBreakMode = .byTruncatingTail
        button.configuration = configuration
        button.contentHorizontalAlignment = .trailing
        button.accessibilityValue = selection.name
        var choices = palettes
        if !choices.contains(selection) { choices.append(selection) }
        button.menu = UIMenu(children: choices.map { palette in
            UIAction(title: palette.name, state: palette == selection ? .on : .off) { _ in
                coordinator.selection.wrappedValue = palette
            }
        })
    }
}
