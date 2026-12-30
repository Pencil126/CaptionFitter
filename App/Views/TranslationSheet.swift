import CaptionFitterCore
import SwiftUI

/// Gives the subtitles a translation, which becomes their secondary subtitles.
struct TranslationSheet: View {
    private enum Method: String {
        case onDevice, paste
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// The main window's, so the translation can still be undone after this sheet is closed.
    let undoManager: UndoManager?

    @AppStorage("translationMethod") private var savedMethod: String?
    @State private var onlyMissing = true
    @State private var pasted = ""
    @State private var match = TranslationParser.Match()
    @State private var copied = false

    var body: some View {
        @Bindable var model = model
        let request = model.translationRequest(onlyMissing: onlyMissing)
        let availability = OnDeviceTranslator.availability(for: request)
        let method = method(availability)

        VStack(alignment: .leading, spacing: 16) {
            Text("Translate Subtitles").font(.title3.bold())

            Picker("Method", selection: Binding(get: { method }, set: { savedMethod = $0.rawValue })) {
                Text("On This Mac").tag(Method.onDevice)
                Text("Paste a Translation").tag(Method.paste)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    Text("Translate Into")
                    HStack(spacing: 20) {
                        Picker("Translate Into", selection: $model.translationTargetID) {
                            ForEach(SpeechLanguage.translationTargets) { Text(CoreMessages.languageName($0)).tag($0.id) }
                        }
                        .labelsHidden()
                        .fixedSize()
                        if model.document.hasSecondaryText {
                            Toggle("Only fill in empty lines", isOn: $onlyMissing)
                                .brandTint()
                        }
                    }
                }
                GridRow {
                    Text("Background")
                    TextField("Title, who is speaking to whom, the mood… (optional)", text: $model.translationBackground, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...3)
                }
            }

            if let obstacle = obstacle(request) {
                Label(obstacle, systemImage: "info.circle")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if method == .paste {
                pasteSection(request)
            } else {
                onDeviceSection(availability)
            }

            HStack(spacing: 12) {
                if method == .paste { pasteStatus(request) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button {
                    if method == .paste {
                        model.applyTranslation(match.texts, of: request, undoManager: undoManager)
                    } else {
                        model.translate(request, undoManager: undoManager)
                    }
                    dismiss()
                } label: {
                    BrandButtonLabel(method == .paste ? "Apply" : "Translate")
                }
                .keyboardShortcut(.defaultAction)
                .brandTint()
                .disabled(method == .paste ? match.texts.isEmpty : obstacle(request) != nil || availability != .available)
            }
        }
        .padding(20)
        .frame(width: 720, height: method == .paste ? 580 : nil)
        .onChange(of: pasted) { match = TranslationParser.match(pasted, to: request) }
        .onChange(of: request.target) { match = TranslationParser.match(pasted, to: request) }
        .onChange(of: onlyMissing) { match = TranslationParser.match(pasted, to: request) }
        .onAppear { model.suggestTranslationBackground() }
    }

    /// Until one is chosen, the one that works.
    private func method(_ availability: OnDeviceTranslator.Availability) -> Method {
        savedMethod.flatMap(Method.init) ?? (availability == .available ? .onDevice : .paste)
    }

    /// Why there is nothing to translate, if that is the case.
    private func obstacle(_ request: TranslationRequest) -> LocalizedStringKey? {
        if request.wanted.isEmpty {
            return "Every line already has a secondary subtitle. Turn off “Only fill in empty lines” to translate them again."
        }
        if request.isAlreadyInTarget {
            return "The video's language is \(CoreMessages.languageName(request.target)) as well. Choose another language to translate into."
        }
        return nil
    }

    // MARK: Translating on this Mac

    @ViewBuilder private func onDeviceSection(_ availability: OnDeviceTranslator.Availability) -> some View {
        Group {
            if let reason = CoreMessages.text(for: availability) {
                Label(reason, systemImage: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
            } else {
                Text("Apple Intelligence translates the subtitles on this Mac, and nothing is uploaded. The result is a first draft, so check every line. For a better translation, choose Paste a Translation.")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Pasting a translation

    @ViewBuilder private func pasteSection(_ request: TranslationRequest) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(request.prompt, forType: .string)
                copied = true
            } label: {
                Label(copied ? LocalizedStringKey("Copied") : "Copy Prompt", systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .disabled(obstacle(request) != nil)
            .task(id: copied) {
                guard copied, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
                copied = false
            }
            Text("Paste the prompt into ChatGPT, Claude, Gemini or another AI, then copy its answer and paste it below. You can also paste a translation you already have.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        HStack(spacing: 12) {
            ScriptEditor(text: $pasted, placeholder: "Paste the translation here…")
            matchList(request)
        }
    }

    /// Each line with the translation found for it.
    private func matchList(_ request: TranslationRequest) -> some View {
        let lines = request.wanted
        return List {
            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: "\(line.number)")
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                        .frame(minWidth: 24, alignment: .trailing)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.text)
                        translation(of: line, at: index)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            // Rows left over when more were pasted than there are lines.
            ForEach(Array(match.unplaced.dropFirst(lines.count).enumerated()), id: \.offset) { _, row in
                Text(row)
                    .foregroundStyle(.orange)
                    .padding(.leading, 32)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary) }
    }

    @ViewBuilder private func translation(of line: TranslationRequest.Line, at index: Int) -> some View {
        if let text = match.texts[line.number] {
            if text.isEmpty {
                Text("Same as the original, left empty").font(.callout).foregroundStyle(.tertiary)
            } else {
                Text(text)
            }
        } else if match.unplaced.indices.contains(index) {
            // Not placed yet; shown side by side to find where the two drift apart.
            Text(match.unplaced[index]).foregroundStyle(.orange)
        } else if !match.texts.isEmpty || !match.unplaced.isEmpty {
            Text("No translation found").font(.callout).foregroundStyle(.orange)
        }
    }

    @ViewBuilder private func pasteStatus(_ request: TranslationRequest) -> some View {
        Group {
            if !match.unplaced.isEmpty {
                Label(
                    match.unplaced.count == request.wanted.count
                        ? LocalizedStringKey("The pasted rows don't seem to be a translation of the lines next to them. Check that each translation is next to its line.")
                        : "\(match.unplaced.count) rows were pasted, but \(request.wanted.count) lines need a translation. Add or remove rows until each one is next to its line.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .symbolRenderingMode(.multicolor)
            } else if !match.texts.isEmpty {
                Text("\(match.texts.count) of \(request.wanted.count) lines matched")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
    }
}
