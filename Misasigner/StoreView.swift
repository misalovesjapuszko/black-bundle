import SwiftUI

// MARK: - Store icon

struct StoreAppIcon: View {
    let urlString: String?
    var size: CGFloat = 58

    private var corner: CGFloat { size * 0.23 }

    var body: some View {
        Group {
            if let url = urlString.flatMap(URL.init(string:)) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .interpolation(.high)
                            .scaledToFill()
                    case .failure:
                        placeholder
                    case .empty:
                        ZStack {
                            placeholder
                            ProgressView()
                                .controlSize(.small)
                        }
                    @unknown default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(.white.opacity(0.14), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.10), radius: 3, y: 1)
        .accessibilityHidden(true)
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [.indigo.opacity(0.85), .purple.opacity(0.65)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "app.dashed")
                .font(.system(size: size * 0.34, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
        }
    }
}

// MARK: - Store

struct StoreView: View {
    @Environment(AppModel.self) private var model

    @State private var query = ""
    @State private var selectedSourceID: String?
    @State private var activeSheet: StoreSheet?

    private enum StoreSheet: Identifiable {
        case app(StoreApp)
        case account
        case sources

        var id: String {
            switch self {
            case .app(let app): return "app-\(app.id)"
            case .account: return "account"
            case .sources: return "sources"
            }
        }
    }

    private var filteredApps: [StoreApp] {
        let selectedSource = model.storeSources.first(where: { $0.url == selectedSourceID })
        return model.storeApps.filter { app in
            let sourceMatches = selectedSourceID == nil
                || selectedSource.map {
                    app.sourceIdentifier == $0.identifier || app.sourceName == $0.name
                } ?? false
            guard sourceMatches else { return false }
            guard !query.isEmpty else { return true }
            return app.name.localizedCaseInsensitiveContains(query)
                || app.bundleIdentifier.localizedCaseInsensitiveContains(query)
                || app.displayDeveloper.localizedCaseInsensitiveContains(query)
        }
    }

    private var featuredApps: [StoreApp] {
        guard query.isEmpty, selectedSourceID == nil else { return [] }
        return Array(filteredApps.prefix(6))
    }

    var body: some View {
        @Bindable var model = model

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    accountCard

                    if let error = model.storeError {
                        storeErrorBanner(error)
                    }

                    if model.storeLoading && model.storeApps.isEmpty {
                        loadingState
                    } else if model.storeApps.isEmpty {
                        emptyState
                    } else {
                        if !featuredApps.isEmpty {
                            featuredSection
                        }
                        sourceSection
                        appsSection
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Store")
            .searchable(text: $query, prompt: "Search apps and sources")
            .refreshable { await model.refreshStore() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        activeSheet = .account
                    } label: {
                        Image(systemName: model.appleAccount == nil ? "person.crop.circle.badge.plus" : "person.crop.circle")
                    }
                    .accessibilityLabel("Apple Account")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        activeSheet = .sources
                    } label: {
                        Image(systemName: "list.bullet.rectangle")
                    }
                    .accessibilityLabel("Sources")
                }
            }
            .sheet(item: $activeSheet) { sheet in
                switch sheet {
                case .app(let app):
                    StoreAppDetailView(app: app)
                case .account:
                    AppleAccountView()
                case .sources:
                    StoreSourcesView()
                }
            }
            .onChange(of: model.showAppleAccount) { _, show in
                if show {
                    activeSheet = .account
                    model.showAppleAccount = false
                }
            }
            .onChange(of: model.showStoreSources) { _, show in
                if show {
                    activeSheet = .sources
                    model.showStoreSources = false
                }
            }
            .onAppear {
                if model.showAppleAccount {
                    activeSheet = .account
                    model.showAppleAccount = false
                }
                if model.showStoreSources {
                    activeSheet = .sources
                    model.showStoreSources = false
                }
            }
            .task { await model.bootstrapStore() }
        }
    }

    // MARK: Account card

    @ViewBuilder
    private var accountCard: some View {
        if let account = model.appleAccount {
            HStack(spacing: 14) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.indigo)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(account.displayName)
                            .font(.headline)
                            .lineLimit(1)
                        if model.appleAuthState == .ready {
                            StatusBadge(kind: .signed, text: "Ready")
                        } else {
                            StatusBadge(kind: .expired, text: "Sign in again")
                        }
                    }
                    Text(account.appleID)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("\(account.teamName) · \(account.teamType)")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                Spacer(minLength: 0)

                Button("Manage") {
                    activeSheet = .account
                }
                .font(.caption.bold())
            }
            .surfaceCard()
        } else {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(.indigo.opacity(0.12))
                    Image(systemName: "person.badge.key.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.indigo)
                }
                .frame(width: 54, height: 54)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Sign in with Apple Account")
                        .font(.headline)
                    Text("Create certificates and profiles on-device. No .p12 or .mobileprovision files from a computer.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)

                Button("Sign In") {
                    activeSheet = .account
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .tint(.indigo)
            }
            .surfaceCard()
        }
    }

    // MARK: Featured

    private var featuredSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Featured")
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text("\(featuredApps.count)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(featuredApps) { app in
                        Button {
                            activeSheet = .app(app)
                        } label: {
                            featuredCard(app)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func featuredCard(_ app: StoreApp) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            StoreAppIcon(urlString: app.iconURL, size: 76)
            Text(app.name)
                .font(.subheadline.bold())
                .lineLimit(1)
            Text(app.displayDeveloper)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(width: 148, alignment: .leading)
        .padding(12)
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
    }

    // MARK: Sources

    private var sourceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Sources")
                    .font(.title3.bold())
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Manage") {
                    activeSheet = .sources
                }
                .font(.caption.bold())
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    sourceChip("All", id: nil, count: model.storeApps.count)
                    ForEach(model.storeSources) { source in
                        sourceChip(source.displayName, id: source.url, count: model.appCount(for: source))
                    }
                }
            }
        }
    }

    private func sourceChip(_ name: String, id: String?, count: Int) -> some View {
        let selected = selectedSourceID == id
        return Button {
            selectedSourceID = id
        } label: {
            HStack(spacing: 6) {
                Text(name)
                    .lineLimit(1)
                Text("\(count)")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        selected ? Color.white.opacity(0.22) : Color.secondary.opacity(0.12),
                        in: Capsule()
                    )
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                selected ? Color.indigo : Color(uiColor: .secondarySystemGroupedBackground),
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: Apps

    private var appsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(query.isEmpty ? "All Apps" : "Results")
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let last = model.storeLastUpdated {
                    Text(Formatters.relative(last))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if filteredApps.isEmpty {
                ContentUnavailableView(
                    "No apps found",
                    systemImage: "magnifyingglass",
                    description: Text("Try another search or source.")
                )
                .frame(maxWidth: .infinity)
                .padding(.vertical, 30)
            } else {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                    spacing: 12
                ) {
                    ForEach(filteredApps) { app in
                        Button {
                            activeSheet = .app(app)
                        } label: {
                            appCard(app)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func appCard(_ app: StoreApp) -> some View {
        HStack(spacing: 11) {
            StoreAppIcon(urlString: app.iconURL, size: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text(app.name)
                    .font(.subheadline.bold())
                    .lineLimit(1)
                Text(app.displayDeveloper)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text("v\(app.latest.version) · \(app.sizeText)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
    }

    // MARK: States

    private var loadingState: some View {
        HStack(spacing: 12) {
            ProgressView()
            VStack(alignment: .leading, spacing: 3) {
                Text("Loading sources…")
                    .font(.subheadline.weight(.medium))
                Text("Fetching app catalogs.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .surfaceCard()
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Store is empty", systemImage: "bag")
        } description: {
            Text("Add an AltStore or SideStore source to browse apps.")
        } actions: {
            Button("Add Source") {
                activeSheet = .sources
            }
            .buttonStyle(.borderedProminent)
            .tint(.indigo)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
    }

    private func storeErrorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .surfaceCard(padding: 12)
    }
}

// MARK: - Store app detail

struct StoreAppDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let app: StoreApp

    @State private var showingAccount = false

    private var libraryApp: LibraryApp? {
        model.apps.first { $0.bundleIdentifier.caseInsensitiveCompare(app.bundleIdentifier) == .orderedSame }
    }

    private var isBusy: Bool {
        model.importing
            || model.signingSession?.isRunning == true
            || model.installingAppID != nil
            || !model.refreshingAppIDs.isEmpty
            || model.autoRefreshRunning
            || (model.storeActionStatus.map { !$0.hasPrefix("Installed") } ?? false)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    header
                    statusCard
                    installButton
                    descriptionSection
                    detailsSection
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(app.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showingAccount) {
                AppleAccountView()
            }
            .onAppear {
                if let status = model.storeActionStatus, !status.contains(app.name) {
                    model.storeActionStatus = nil
                }
                model.storeLastError = nil
            }
        }
    }

    private var header: some View {
        VStack(spacing: 12) {
            StoreAppIcon(urlString: app.iconURL, size: 104)
            Text(app.name)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
            Text(app.displayDeveloper)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let subtitle = app.subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
            HStack(spacing: 8) {
                StatusBadge(kind: .unsigned, text: "v\(app.latest.version)")
                StatusBadge(kind: .unsigned, text: app.sizeText)
                if let minOS = app.latest.minOSVersion, !minOS.isEmpty {
                    StatusBadge(kind: .unsigned, text: "iOS \(minOS)+")
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var statusCard: some View {
        if model.storeActionStatus != nil || model.storeLastError != nil || model.importing || model.signingSession?.isRunning == true || model.installingAppID != nil {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    if model.storeLastError != nil {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.red)
                    } else if isBusy || model.storeActionStatus?.hasPrefix("Installed") != true {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                    Text(model.storeActionStatus ?? model.importProgress ?? model.installPhase ?? (model.storeLastError == nil ? "Working…" : "Install failed"))
                        .font(.subheadline.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let error = model.storeLastError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let progress = model.storeDownloadProgress {
                    ProgressView(value: progress)
                        .tint(.indigo)
                }
                if model.importing, let progress = model.importProgress {
                    Text(progress)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let session = model.signingSession, session.isRunning {
                    Text(session.phase)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if model.installingAppID != nil, let phase = model.installPhase {
                    Text(phase)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .surfaceCard(padding: 14)
        }
    }

    @ViewBuilder
    private var installButton: some View {
        if model.appleAccount == nil {
            VStack(spacing: 8) {
                Button {
                    showingAccount = true
                } label: {
                    Label("Sign in with Apple Account to Install", systemImage: "person.badge.key.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(.indigo)

                Text("No .p12 or .mobileprovision needed. The profile is created on this device.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        } else if !PairingInstaller.hasPairingFile {
            VStack(spacing: 8) {
                Button {
                    model.tab = .settings
                    dismiss()
                } label: {
                    Label("Set Up Device Install", systemImage: "link.badge.plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(.orange)

                Text("Install a pairing file once in Settings → Device install. Installation then works offline through Black Bundle's built-in tunnel.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        } else {
            Button {
                Task { await model.installStoreApp(app) }
            } label: {
                HStack(spacing: 8) {
                    if isBusy {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: "arrow.down.app.fill")
                    }
                    Text(isBusy ? "Installing…" : (libraryApp == nil ? "Install" : "Reinstall"))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(.indigo)
            .disabled(isBusy || model.autoRefreshRunning)

            if let libraryApp {
                Button {
                    model.tab = .library
                    dismiss()
                } label: {
                    Label("Open \(libraryApp.displayName) in Apps", systemImage: "square.grid.2x2")
                }
                .font(.footnote)
            }
        }
    }

    @ViewBuilder
    private var descriptionSection: some View {
        if let description = app.localizedDescription, !description.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("About")
                    .font(.headline)
                Text(description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .surfaceCard()
        }
    }

    private var detailsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Details")
                .font(.headline)
            InfoRow("Bundle ID", app.bundleIdentifier, monospaced: true)
            InfoRow("Version", app.latest.version)
            InfoRow("Size", app.sizeText)
            InfoRow("Source", app.sourceName)
            if let date = app.latest.date {
                InfoRow("Updated", Formatters.day(date))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard()
    }
}
