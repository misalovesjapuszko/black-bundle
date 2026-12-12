import SwiftUI

struct StoreSourcesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var showingAddSource = false
    @State private var sourceURL = ""
    @State private var addError: String?
    @State private var refreshing = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if model.storeSources.isEmpty {
                        Text("No sources yet.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(model.storeSources) { source in
                            sourceRow(source)
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) {
                                        model.removeStoreSource(source)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                        }
                    }
                } header: {
                    Text("Sources")
                } footer: {
                    Text("Black Bundle reads AltStore/SideStore-compatible JSON sources. Apps download directly from the source's own URLs.")
                }

                Section {
                    Button {
                        sourceURL = ""
                        showingAddSource = true
                    } label: {
                        Label("Add source", systemImage: "plus.circle")
                    }

                    Button {
                        Task {
                            refreshing = true
                            await model.refreshStore()
                            refreshing = false
                        }
                    } label: {
                        HStack {
                            Label("Refresh all sources", systemImage: "arrow.clockwise")
                            if refreshing {
                                Spacer()
                                ProgressView()
                                    .controlSize(.small)
                            }
                        }
                    }
                    .disabled(refreshing || model.storeLoading)

                    Button {
                        Task {
                            refreshing = true
                            await model.restoreRecommendedStoreSources()
                            refreshing = false
                        }
                    } label: {
                        Label("Restore recommended sources", systemImage: "wand.and.stars")
                    }
                    .disabled(refreshing || model.storeLoading)
                }

                if let addError {
                    Section {
                        Text(addError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                if let error = model.storeError {
                    Section {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    } header: {
                        Text("Last refresh warnings")
                    }
                }
            }
            .navigationTitle("Sources")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("Add Source", isPresented: $showingAddSource) {
                TextField("https://example.com/apps.json", text: $sourceURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                Button("Add") {
                    guard let url = URL(string: sourceURL.trimmingCharacters(in: .whitespacesAndNewlines)),
                          let scheme = url.scheme?.lowercased(),
                          scheme == "https" || scheme == "http" else {
                        addError = "Enter a full source URL beginning with https://."
                        return
                    }
                    addError = nil
                    Task { await model.addStoreSource(sourceURL) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Enter an AltStore or SideStore source URL.")
            }
        }
    }

    private func sourceRow(_ source: StoreSourceRecord) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: "list.bullet.rectangle.portrait.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.indigo)
                .frame(width: 34, height: 34)
                .background(.indigo.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))

            VStack(alignment: .leading, spacing: 3) {
                Text(source.displayName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(source.url)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(spacing: 8) {
                    if let count = source.appCount {
                        Text("\(count) apps")
                    }
                    if let date = source.lastFetchedAt {
                        Text("Updated \(Formatters.relative(date))")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }
}
