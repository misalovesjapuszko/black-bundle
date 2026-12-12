import SwiftUI
import UIKit

// MARK: - App icon

final class IconImageCache {
    static let shared = IconImageCache()
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 40
    }

    func image(at url: URL) -> UIImage? {
        let key = url.path as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let image = UIImage(contentsOfFile: url.path) else {
            return nil
        }

        // App icons can be 1024×1024. Downscale once for the list/detail views
        // so a large library does not keep tens of megabytes of full-size icons.
        let maxDimension: CGFloat = 256
        let longest = max(image.size.width, image.size.height)
        let stored: UIImage
        if longest > maxDimension, longest > 0 {
            let scale = maxDimension / longest
            let size = CGSize(
                width: max(1, floor(image.size.width * scale)),
                height: max(1, floor(image.size.height * scale))
            )
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 1
            stored = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
        } else {
            stored = image
        }

        cache.setObject(stored, forKey: key)
        return stored
    }

    func remove(at url: URL) {
        cache.removeObject(forKey: url.path as NSString)
    }
}

struct AppIconView: View {
    let app: LibraryApp
    var size: CGFloat = 56

    var body: some View {
        Group {
            if let image = iconImage {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
            } else {
                GeneratedAppIcon(
                    name: app.displayName,
                    identifier: app.bundleIdentifier,
                    size: size
                )
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.23, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.10), radius: 3, y: 1)
        .accessibilityHidden(true)
    }

    private var iconImage: UIImage? {
        guard let iconName = app.iconFileName else { return nil }
        return IconImageCache.shared.image(
            at: AppPaths.icons.appendingPathComponent(iconName)
        )
    }
}

struct GeneratedAppIcon: View {
    let name: String
    let identifier: String
    let size: CGFloat

    private static let palettes: [(Color, Color)] = [
        (Color(red: 0.28, green: 0.25, blue: 0.78), Color(red: 0.55, green: 0.36, blue: 0.92)),
        (Color(red: 0.10, green: 0.50, blue: 0.72), Color(red: 0.24, green: 0.78, blue: 0.72)),
        (Color(red: 0.86, green: 0.32, blue: 0.48), Color(red: 0.98, green: 0.58, blue: 0.32)),
        (Color(red: 0.18, green: 0.62, blue: 0.40), Color(red: 0.55, green: 0.82, blue: 0.35)),
        (Color(red: 0.42, green: 0.28, blue: 0.72), Color(red: 0.82, green: 0.36, blue: 0.66)),
        (Color(red: 0.16, green: 0.32, blue: 0.60), Color(red: 0.32, green: 0.62, blue: 0.92))
    ]

    private var palette: (Color, Color) {
        let seed = (identifier + name).unicodeScalars.reduce(0) { partial, scalar in
            partial &+ Int(scalar.value)
        }
        let index = abs(seed % Self.palettes.count)
        return Self.palettes[index]
    }

    private var initials: String {
        let words = name
            .split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" })
            .prefix(2)
        let letters = words.compactMap(\.first).map(String.init).joined()
        return letters.isEmpty ? "IPA" : letters.uppercased()
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [palette.0, palette.1],
                startPoint: .bottomLeading,
                endPoint: .topTrailing
            )

            Canvas { context, canvasSize in
                let center = CGPoint(x: canvasSize.width * 1.02, y: -canvasSize.height * 0.10)
                for radius in stride(from: canvasSize.width * 0.25, through: canvasSize.width * 0.9, by: canvasSize.width * 0.16) {
                    let rect = CGRect(
                        x: center.x - radius,
                        y: center.y - radius,
                        width: radius * 2,
                        height: radius * 2
                    )
                    context.stroke(
                        Path(ellipseIn: rect),
                        with: .color(.white.opacity(0.08)),
                        lineWidth: 1
                    )
                }
            }

            Text(initials)
                .font(.system(size: size * 0.34, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.18), radius: 1, y: 1)
        }
    }
}

// MARK: - Import card

struct ImportCard: View {
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 11) {
            ZStack {
                ForEach(0..<3) { index in
                    RoundedRectangle(cornerRadius: 11)
                        .fill(index == 2 ? Color.white : Color.white.opacity(0.24))
                        .frame(width: 44, height: 44)
                        .overlay {
                            if index == 2 {
                                Image(systemName: "shippingbox.fill")
                                    .foregroundStyle(.indigo)
                                    .font(.title3)
                            }
                        }
                        .rotationEffect(.degrees(Double(index - 2) * 13))
                        .offset(x: CGFloat(index - 2) * 5, y: CGFloat(2 - index) * 2)
                }
            }
            .padding(.leading, 9)
            .padding(.bottom, 8)
            .accessibilityHidden(true)

            Text("Import an IPA")
                .font(compact ? .title3.bold() : .title.bold())
            HStack(spacing: 10) {
                Text("Choose a file to sign on this device")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.85))
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.right.circle.fill")
                    .font(.title2)
            }
        }
        .padding(compact ? 18 : 22)
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.18, green: 0.13, blue: 0.46),
                        Color(red: 0.37, green: 0.30, blue: 0.80)
                    ],
                    startPoint: .bottomLeading,
                    endPoint: .topTrailing
                )
                Canvas { context, size in
                    let center = CGPoint(x: size.width * 1.03, y: -16)
                    for radius in stride(from: 40, through: 260, by: 18) {
                        let r = CGFloat(radius)
                        context.stroke(
                            Path(ellipseIn: CGRect(
                                x: center.x - r,
                                y: center.y - r,
                                width: r * 2,
                                height: r * 2
                            )),
                            with: .color(.white.opacity(0.11)),
                            lineWidth: 1
                        )
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 21, style: .continuous))
    }
}

// MARK: - Small UI pieces

struct StatusBadge: View {
    enum Kind {
        case signed
        case unsigned
        case installed
        case expired
        case refresh
        case reading
    }

    let kind: Kind
    var text: String?

    var body: some View {
        Text(text ?? label)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(color.opacity(0.12), in: Capsule())
    }

    private var label: String {
        switch kind {
        case .signed: return "Signed"
        case .unsigned: return "Unsigned"
        case .installed: return "Installed"
        case .expired: return "Expired"
        case .refresh: return "Refresh"
        case .reading: return "Reading"
        }
    }

    private var color: Color {
        switch kind {
        case .signed: return .green
        case .unsigned: return .indigo
        case .installed: return .blue
        case .expired: return .red
        case .refresh: return .orange
        case .reading: return .orange
        }
    }
}

struct InfoRow: View {
    let title: String
    let value: String
    var monospaced = false

    init(_ title: String, _ value: String, monospaced: Bool = false) {
        self.title = title
        self.value = value
        self.monospaced = monospaced
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(.subheadline, design: monospaced ? .monospaced : .default))
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}

extension View {
    func surfaceCard(padding: CGFloat = 16) -> some View {
        self
            .padding(padding)
            .background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
    }
}

struct ProgressLogView: View {
    let messages: [String]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(messages.enumerated()), id: \.offset) { index, message in
                        Text(message)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(index)
                    }
                }
                .padding(12)
            }
            .frame(height: 150)
            .background(
                Color(uiColor: .tertiarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .onChange(of: messages.count) { _, count in
                guard count > 0 else { return }
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo(count - 1, anchor: .bottom)
                }
            }
        }
    }
}

struct InstallProgressCard: View {
    let phase: String
    let uploadProgress: Double
    let installProgress: Double
    var pairing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                ProgressView()
                    .controlSize(.small)
                Text(phase)
                    .font(.subheadline.weight(.semibold))
            }

            if pairing {
                progressRow(
                    title: "Sending IPA",
                    value: uploadProgress,
                    symbol: "arrow.up.circle"
                )
                progressRow(
                    title: "Installing",
                    value: installProgress,
                    symbol: "arrow.down.app"
                )
            }

            Text(pairing
                 ? "Keep Black Bundle open and the built-in local tunnel connected until installation finishes."
                 : "iOS is processing the install request.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .surfaceCard()
    }

    private func progressRow(title: String, value: Double, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(title, systemImage: symbol)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(Int((min(max(value, 0), 1) * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: min(max(value, 0), 1))
        }
    }
}
