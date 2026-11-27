import SwiftUI

struct JournalPage<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) { content }
                .frame(maxWidth: 820, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 30)
                .frame(maxWidth: .infinity, alignment: .top)
        }
        .background(scheme == .dark ? Color(red: 0.09, green: 0.12, blue: 0.10)
                    : Color(red: 0.95, green: 0.96, blue: 0.92))
    }
}

struct JournalBanner<Footer: View>: View {
    let eyebrow: String
    let title: String
    let subtitle: String
    @ViewBuilder let footer: Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(eyebrow, systemImage: "leaf")
                .font(.caption.weight(.semibold)).tracking(1.6)
                .foregroundStyle(Color(red: 0.82, green: 0.91, blue: 0.70))
            Text(title).font(.system(.largeTitle, design: .serif, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            Text(subtitle).font(.subheadline)
                .foregroundStyle(.white.opacity(0.87))
                .fixedSize(horizontal: false, vertical: true)
            footer
                .padding(.top, 3)
        }
        .foregroundStyle(.white)
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 20)
                .fill(LinearGradient(colors: [Color(red: 0.09, green: 0.25, blue: 0.19),
                                              Color(red: 0.19, green: 0.34, blue: 0.22)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "bird.fill")
                        .font(.system(size: 128, weight: .light))
                        .foregroundStyle(.white.opacity(0.09))
                        .rotationEffect(.degrees(-9))
                        .offset(x: 16, y: 20)
                        .accessibilityHidden(true)
                }
                .clipShape(RoundedRectangle(cornerRadius: 20))
        }
    }
}

struct JournalCard<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @ViewBuilder let content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(scheme == .dark ? Color(red: 0.15, green: 0.18, blue: 0.16) : .white,
                        in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(.primary.opacity(0.07), lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
}

struct JournalRow: View {
    let name: String
    let scientificName: String?
    let metadata: String
    let pending: Bool
    var opensDetail = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "bird")
                .font(.body.weight(.medium))
                .frame(width: 38, height: 38)
                .foregroundStyle(.primary)
                .background(Color.green.opacity(0.14), in: RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.headline)
                if let scientificName, !scientificName.isEmpty {
                    Text(scientificName).font(.subheadline.italic()).foregroundStyle(.secondary)
                }
                if !metadata.isEmpty {
                    Text(metadata).font(.subheadline).foregroundStyle(.secondary)
                }
                if pending {
                    Label("Waiting to sync", systemImage: "arrow.up.circle")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if opensDetail {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 15).padding(.vertical, 13)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
