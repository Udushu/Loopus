import AnalyticsCore
import Domain
import SwiftUI

/// The owner's note on the chosen cycle (ADR 0017, PR 6). Shown apart from what Loop reported, in the owner's own
/// words, and never read by any calculation.
struct ReplayNoteSection: View {
    let cycle: ReplayCycle
    @Environment(LiveData.self) private var store
    @Environment(\.theme) private var theme
    @State private var editing = false

    private var site: String { store.reportLoader.replay.scope }
    private var note: ReplayNote? { store.journal.book(isDemo: store.isDemo).note(for: cycle.anchor, site: site) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "My note", caption: "your words, not from Loop")
            if let note {
                HStack(alignment: .top, spacing: 10) {
                    Rectangle().fill(theme.accent).frame(width: 3).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(note.text).italic().foregroundStyle(theme.ink)
                        Text("Written \(note.writtenAt.formatted(date: .abbreviated, time: .shortened)). Kept on this iPhone only.")
                            .font(.caption).foregroundStyle(theme.ink2)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Your note: \(note.text)")
                .accessibilityIdentifier("replayNoteText")
            }
            Button(note == nil ? "Add a note" : "Edit note") { editing = true }
                .frame(minHeight: 44)
                .accessibilityIdentifier("replayNoteEdit")
            if let failure = store.journal.failure {
                Text(failure).font(.footnote).foregroundStyle(theme.ink2)
            }
        }
        .task { if !store.isDemo { store.journal.load() } }
        .sheet(isPresented: $editing) {
            ReplayNoteEditor(initial: note?.text ?? "", canDelete: note != nil) { text in
                store.journal.set(text, for: cycle.anchor, site: site, isDemo: store.isDemo)
            } onDelete: {
                store.journal.remove(for: cycle.anchor, site: site, isDemo: store.isDemo)
            }
        }
    }
}

private struct ReplayNoteEditor: View {
    let initial: String
    let canDelete: Bool
    let onSave: (String) -> Void
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @State private var text = ""

    init(initial: String, canDelete: Bool, onSave: @escaping (String) -> Void, onDelete: @escaping () -> Void) {
        self.initial = initial
        self.canDelete = canDelete
        self.onSave = onSave
        self.onDelete = onDelete
        _text = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What you want to remember about this cycle", text: $text, axis: .vertical)
                        .lineLimit(3...10)
                        .accessibilityIdentifier("replayNoteField")
                        .onChange(of: text) { if text.count > ReplayNote.maxLength { text = String(text.prefix(ReplayNote.maxLength)) } }
                } footer: {
                    Text("\(text.count) of \(ReplayNote.maxLength) characters. Kept only on this iPhone, left out of backups, never sent to Nightscout, and only in an export when you include your notes. Deleted when the site is disconnected.")
                }
                if canDelete {
                    Section {
                        Button("Delete note", role: .destructive) {
                            onDelete()
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("My note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(text)
                        dismiss()
                    }
                    .accessibilityIdentifier("replayNoteSave")
                }
            }
        }
    }
}

/// Chooses what to export, warns that the files hold health data, then opens the share sheet (spec §11.5).
struct ReplayExportSheet: View {
    let cycle: ReplayCycle
    let day: ReplayDay
    @Environment(LiveData.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @State private var scope = ReplayExportWriter.Scope.cycle
    /// Off each time: the owner turns notes on for one export.
    @State private var includeNotes = false
    @State private var isWriting = false
    @State private var files: ExportFiles?
    @State private var failed = false

    private var site: String { store.reportLoader.replay.scope }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Export", selection: $scope) {
                        ForEach(ReplayExportWriter.Scope.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("replayExportScope")
                    Toggle("Include my notes", isOn: $includeNotes)
                        .accessibilityIdentifier("replayExportNotes")
                } footer: {
                    Text("Four CSV files: the cycles with what Loop reported and when, each original forecast, the outcomes with how they were matched, and a summary with the data coverage. Glucose in mg/dL. No site address, token, record ID or device name. Failure text only where it holds no address.")
                }
                Section {
                    Label {
                        Text("The files contain health data. Once shared they leave this app's protection, and anyone you share them with can read them. Loopus keeps no copy after the share sheet closes.")
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                    }
                    .foregroundStyle(theme.ink)
                    .accessibilityIdentifier("replayExportWarning")
                    Button(isWriting ? "Preparing…" : "Export and share") { start() }
                        .disabled(isWriting)
                        .accessibilityIdentifier("replayExportShare")
                }
            }
            .navigationTitle("Export cycles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .alert("Export failed", isPresented: $failed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("The files could not be written. Nothing was shared.")
            }
            .sheet(item: $files) { f in
                ActivityView(items: f.urls) { files = nil }
                    .onDisappear { ReportModel.deleteExport(f.urls) }
            }
        }
    }

    private func start() {
        isWriting = true
        let loader = store.reportLoader
        let unit = store.unit
        var notes: [String: String]?
        if includeNotes {
            let book = store.journal.book(isDemo: store.isDemo)
            let shown = scope == .cycle ? [cycle] : day.window.cycles
            notes = Dictionary(shown.compactMap { c in book.note(for: c.anchor, site: site).map { (c.id, $0.text) } },
                               uniquingKeysWith: { a, _ in a })
        }
        let scope = scope, cycle = cycle, day = day, chosen = notes
        Task {
            do {
                files = ExportFiles(urls: try await ReplayExportWriter.write(scope: scope, cycle: cycle, day: day, loader: loader,
                                                                             unit: unit, notes: chosen))
            } catch {
                failed = true
            }
            isWriting = false
        }
    }
}
