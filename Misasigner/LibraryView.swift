import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @Environment(AppModel.self) private var model

    @State private var picking = false
    @State private var query = ""
    @State private var filter: Filter = .all

    private enum Filter: String, CaseIterable, Identifiable {
        case all = "All"
        case signed = "Signed"
        case unsigned = "Unsigned"

        var id: String { rawValue }
    }

    private var visibleApps: [LibraryApp] {
        let matchingQuery = model.apps.filter { app in
            guard !query.isEmpty else { return true }
            return app.displayName.localizedCaseInsensitiveContains(query)
                || app.bundleIdentifier.localizedCaseInsensitiveContains(query)
                || app.fileName.localizedCaseInsensitiveContains(query)
        }

        switch filter {
        case .all:
            return matchingQuery
        case .signed:
            return matchingQuery.filter { model.signedURL(for: $0) != nil }
        case .unsigned:
            return matchingQuery.filter { model.signedURL(for: $0) == nil }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Button {
                        picking = true
                    } label: {
                        ImportCard()
                    }
                    .buttonStyle(.plain)
                    .disabled(model.importing)
                    .opacity(model.importing ? 0.65 : 1)

                    if model.importing {
                        HStack(spacing: 12) {
                            ProgressView()
                            VStack(alignment: .leading, spacing: 3) {
                                Text(model.importProgress ?? "Importing…")
                                    .font(.subheadline.weight(.medium))
                                Text("Large IPAs can take a moment to copy.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .surfaceCard()
                    }

                    if model.credentials.isEmpty || model.profiles.isEmpty {
                        if model.appleAccount == nil {
                            setupBanner
                        }
                    }

                    if !model.appsNeedingRefresh.isEmpty || model.autoRefreshRunning {
                        refreshBanner
                    }

                    HStack(alignment: .firstTextBaseline) {
                        Text("My Apps")
                            .font(.title2.bold())
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        if !model.apps.isEmpty {
                            Text("\(model.apps.count)")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }

                    if !model.apps.isEmpty {
                        Picker("Filter", selection: $filter) {
                            ForEach(Filter.allCases) { item in
                                Text(item.rawValue).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    if visibleApps.isEmpty {
                        emptyState
                    } else {
                        VStack(spacing: 0) {
                            ForEach(visibleApps) { app in
                                NavigationLink(value: app.id) {
                                    appRow(app)
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(role: .destructive) {
                                        model.deleteApp(app)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }

                                if app.id != visibleApps.last?.id {
                                    Divider()
                                        .padding(.leading, 69)
                                }
                            }
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .background(
                            Color(uiColor: .secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                        )
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Apps")
            .searchable(text: $query, prompt: "Search your apps")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        picking = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .disabled(model.importing)
                }
            }
            .fileImporter(
                isPresented: $picking,
                allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .data],
                allowsMultipleSelection: true
            ) { result in
                switch result {
                case .success(let urls):
                    Task {
                        for url in urls {
                            await model.importIPA(from: url)
                        }
                    }
                case .failure(let error):
                    if (error as NSError).code != NSUserCancelledError {
                        model.presentError("Import failed", error.localizedDescription)
                    }
                }
            }
            .navigationDestination(for: UUID.self) { appID in
                AppDetailView(appID: appID)
            }
        }
    }

    @ViewBuilder
    private var refreshBanner: some View {
        HStack(alignment: .top, spacing: 13) {
            Image(systemName: model.autoRefreshRunning ? "arrow.triangle.2.circlepath" : "exclamationmark.triangle.fill")
                .font(.title3)
                .foregroundStyle(.orange)
                .frame(width: 38, height: 38)
                .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 5) {
                Text(model.autoRefreshRunning
                     ? "Refreshing apps…"
                     : "\(model.appsNeedingRefresh.count) \(model.appsNeedingRefresh.count == 1 ? "app needs" : "apps need") refresh")
                    .font(.subheadline.bold())
                Text(model.autoRefreshStatus ?? (model.refreshableApps.isEmpty
                     ? "Sign in with Apple Account in Store, import a fresh profile, or sign the app again before refreshing."
                     : "A signing profile is close to expiry. Refresh with the newest imported profile."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !model.autoRefreshRunning && !model.refreshableApps.isEmpty {
                    Button("Refresh now") {
                        model.refreshAllDue()
                    }
                    .font(.caption.bold())
                    .padding(.top, 2)
                    .disabled(model.installingAppID != nil
                              || model.signingSession?.isRunning == true
                              || !model.refreshingAppIDs.isEmpty)
                }
            }

            Spacer(minLength: 0)

            if model.autoRefreshRunning {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .surfaceCard(padding: 14)
    }

    private var setupBanner: some View {
        HStack(alignment: .top, spacing: 13) {
            Image(systemName: "key.fill")
                .font(.title3)
                .foregroundStyle(.indigo)
                .frame(width: 38, height: 38)
                .background(.indigo.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 5) {
                Text("Finish signing setup")
                    .font(.subheadline.bold())
                Text("Sign in with your Apple Account in Store to create the certificate and profile on this device.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Open Store") {
                    model.tab = .store
                    model.showAppleAccount = true
                }
                .font(.caption.bold())
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .surfaceCard(padding: 14)
    }

    @ViewBuilder
    private var emptyState: some View {
        if !query.isEmpty {
            ContentUnavailableView.search(text: query)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
        } else if !model.apps.isEmpty {
            ContentUnavailableView(
                "Nothing here",
                systemImage: "line.3.horizontal.decrease.circle",
                description: Text("No apps match this filter.")
            )
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
        } else {
            ContentUnavailableView {
                Label("No apps yet", systemImage: "shippingbox")
            } description: {
                Text("Import an IPA to sign it on this device.")
            } actions: {
                Button("Import IPA") { picking = true }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
        }
    }

    private func appRow(_ app: LibraryApp) -> some View {
        HStack(spacing: 13) {
            AppIconView(app: app, size: 56)

            VStack(alignment: .leading, spacing: 4) {
                Text(app.displayName)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(app.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(Formatters.bytes(app.sizeBytes))
                    if app.signedAt != nil {
                        Text("·")
                        Text(Formatters.relative(app.signedAt))
                    }
                }
                .font(.caption)
                .foregroundStyle(.tertiary)
            }

            Spacer(minLength: 4)

            if model.metadataLoading.contains(app.id) {
                ProgressView()
                    .controlSize(.small)
            } else if model.refreshingAppIDs.contains(app.id) {
                ProgressView()
                    .controlSize(.small)
            } else if model.isProfileExpired(app) {
                StatusBadge(kind: .expired)
            } else if model.isRefreshDue(app) {
                StatusBadge(kind: .refresh)
            } else if app.installedAt != nil {
                StatusBadge(kind: .installed)
            } else if model.signedURL(for: app) != nil {
                StatusBadge(kind: .signed)
            } else {
                StatusBadge(kind: .unsigned)
            }

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}
