import SwiftUI

/// Every selectable row comes from the provider catalog, including any default
/// alias the provider itself returns. Empty/stale selections are labels, not rows.
struct CatalogModelPicker: View {
    let provider: AppConfig.Provider
    @Binding var selection: String
    @ObservedObject private var catalog = ModelCatalog.shared

    private var models: [(id: String, name: String)] { catalog.models(for: provider) }
    private var selectedID: String { AppConfig.resolvedModel(selection, for: provider) }

    var body: some View {
        LabeledContent("Default model") {
            Menu {
                ForEach(models, id: \.id) { model in
                    Button { selection = model.id } label: {
                        if model.id == selectedID { Label(model.name, systemImage: "checkmark") }
                        else { Text(model.name) }
                    }
                }
            } label: {
                Text(models.first { $0.id == selectedID }?.name
                     ?? (models.isEmpty ? "Models unavailable" : "Choose a model"))
            }
            .disabled(models.isEmpty)
        }
    }
}

/// Passive status: both catalogs update automatically; there is no refresh button.
struct ModelCatalogStatus: View {
    @ObservedObject private var catalog = ModelCatalog.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if !catalog.refreshing.isEmpty {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Updating model lists…")
                }
            }
            ForEach(AppConfig.Provider.allCases, id: \.self) { provider in
                if let error = catalog.errors[provider] {
                    Text(error + (catalog.models(for: provider).isEmpty ? "" : " Using the saved model list."))
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .task { catalog.refreshIfNeeded() }
    }
}

/// Effort levels the selected model supports; hidden for models without an effort setting.
struct ReasoningPicker: View {
    let title: String
    let provider: AppConfig.Provider
    let model: String
    @Binding var selection: String
    @ObservedObject private var catalog = ModelCatalog.shared

    private var levels: [String]? { catalog.efforts(for: provider, model: model) }
    private var defaultLabel: String {
        guard provider == .gpt, let metadata = CodexModels.selected(model, in: catalog.gptModels) else { return "Model default" }
        return "Default (\(metadata.defaultReasoningEffort.capitalized))"
    }
    private var effectiveSelection: Binding<String> {
        Binding(get: {
            guard let levels, !levels.contains(selection) else { return selection }
            return ""
        }, set: { selection = $0 })
    }

    var body: some View {
        if levels?.isEmpty != true {
            Picker(title, selection: effectiveSelection) {
                Text(defaultLabel).tag("")
                ForEach(levels ?? [], id: \.self) { level in
                    Text(CodexModel.Effort.label(level)).tag(level).help(help(for: level))
                }
                if levels == nil && !selection.isEmpty {
                    Text("Saved: \(selection.capitalized)").tag(selection)
                }
            }
        }
    }

    private func help(for level: String) -> String {
        guard provider == .gpt else { return "" }
        return CodexModels.selected(model, in: catalog.gptModels)?
            .supportedReasoningEfforts.first { $0.id == level }?.description ?? ""
    }
}
