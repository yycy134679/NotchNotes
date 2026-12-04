import NotchNotesCore
import SwiftUI

struct TrashSidebarView: View {
    @ObservedObject var store: NoteStore
    @Binding var selectedTrashedTabID: UUID?
    let size: CGSize
    var language: AppLanguage = .english
    let onBack: () -> Void
    let onRestore: (UUID) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isConfirmingEmpty = false

    private let headerHeight: CGFloat = 34
    private let confirmBannerHeight: CGFloat = 34

    private var theme: NotchTheme {
        NotchTheme(colorScheme: colorScheme)
    }

    private var strings: AppStrings {
        AppStrings(language: language)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(TabIconButtonStyle())
                .fixedSize()
                .help(strings.backToNotes)
                .accessibilityLabel(strings.backToNotes)

                Text(strings.trashTitle)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(theme.ink(0.86))
                    .lineLimit(1)

                Spacer(minLength: 4)

                if !store.trashedTabs.isEmpty {
                    Button {
                        withAnimation(.easeOut(duration: 0.14)) {
                            isConfirmingEmpty.toggle()
                        }
                    } label: {
                        Text(strings.emptyTrash)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.red.opacity(0.82))
                            .padding(.horizontal, 6)
                            .frame(height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(strings.emptyTrash)
                }
            }
            .padding(.horizontal, 6)
            .frame(width: size.width, height: headerHeight)

            Rectangle()
                .fill(theme.separatorColor)
                .frame(width: size.width, height: 1)

            if isConfirmingEmpty && !store.trashedTabs.isEmpty {
                HStack(spacing: 6) {
                    Text(strings.emptyTrashInlinePrompt)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.red.opacity(0.88))
                        .lineLimit(1)

                    Spacer(minLength: 2)

                    Button {
                        withAnimation(.easeOut(duration: 0.14)) {
                            isConfirmingEmpty = false
                        }
                    } label: {
                        Text(strings.cancelAction)
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.ink(0.66))
                            .padding(.horizontal, 5)
                            .frame(height: 20)
                    }
                    .buttonStyle(.plain)

                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            isConfirmingEmpty = false
                            selectedTrashedTabID = nil
                            store.emptyTrash()
                        }
                    } label: {
                        Text(strings.emptyTrash)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .frame(height: 20)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(.red.opacity(0.82))
                            )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 8)
                .frame(width: size.width, height: confirmBannerHeight)
                .background(.red.opacity(0.10))

                Rectangle()
                    .fill(theme.separatorColor)
                    .frame(width: size.width, height: 1)
            }

            if store.trashedTabs.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "trash")
                        .font(.system(size: 18, weight: .light))
                        .foregroundStyle(theme.ink(0.28))
                    Text(strings.trashEmptyTitle)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.ink(0.54))
                    Text(strings.trashEmptySubtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.ink(0.38))
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 12)
                .frame(width: size.width, height: listHeight, alignment: .center)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 3) {
                        ForEach(store.trashedTabs) { item in
                            let isSelected = item.id == selectedTrashedTabID
                            let title = store.trashedTitle(for: item, language: language)
                            let daysRemaining = NoteStorage.remainingTrashDays(for: item)
                            TrashSidebarRowView(
                                title: title,
                                subtitle: strings.trashRemainingDays(daysRemaining),
                                language: language,
                                isSelected: isSelected,
                                onSelect: {
                                    selectedTrashedTabID = item.id
                                },
                                onRestore: {
                                    onRestore(item.id)
                                },
                                onDeletePermanently: {
                                    withAnimation(.easeOut(duration: 0.16)) {
                                        store.permanentlyDeleteTrashedTab(item.id)
                                    }
                                }
                            )
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 6)
                }
                .frame(width: size.width, height: listHeight, alignment: .top)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .onChange(of: store.trashedTabs.isEmpty) { _, isEmpty in
            if isEmpty {
                isConfirmingEmpty = false
            }
        }
    }

    private var listHeight: CGFloat {
        let confirmHeight = (isConfirmingEmpty && !store.trashedTabs.isEmpty)
            ? (confirmBannerHeight + 1)
            : 0
        return max(size.height - headerHeight - 1 - confirmHeight, 0)
    }
}

private struct TrashSidebarRowView: View {
    let title: String
    let subtitle: String
    let language: AppLanguage
    let isSelected: Bool
    let onSelect: () -> Void
    let onRestore: () -> Void
    let onDeletePermanently: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    private var theme: NotchTheme {
        NotchTheme(colorScheme: colorScheme)
    }

    private var strings: AppStrings {
        AppStrings(language: language)
    }

    var body: some View {
        HStack(spacing: 4) {
            Capsule(style: .continuous)
                .fill(theme.ink(isSelected ? 0.72 : 0))
                .frame(width: 2.5, height: 18)
                .padding(.leading, 4)

            Button(action: onSelect) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 11.5, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(theme.ink(isSelected ? 0.94 : (isHovering ? 0.82 : 0.66)))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Text(subtitle)
                        .font(.system(size: 9.5))
                        .foregroundStyle(theme.ink(isSelected ? 0.50 : 0.38))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
                .padding(.leading, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isHovering || isSelected {
                Button(action: onRestore) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(theme.ink(0.74))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(strings.restoreNote)
                .accessibilityLabel(strings.restoreNote)
            }
        }
        .padding(.trailing, 4)
        .frame(maxWidth: .infinity)
        .frame(minHeight: 38)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(theme.ink(
                    dark: isSelected ? 0.105 : (isHovering ? 0.055 : 0),
                    light: isSelected ? 0.08 : (isHovering ? 0.045 : 0)
                ))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(theme.ink(isSelected ? 0.12 : (isHovering ? 0.05 : 0)), lineWidth: 1)
        }
        .onHover { isHovering = $0 }
        .help(title)
        .contextMenu {
            Button {
                onRestore()
            } label: {
                Label(strings.restoreNote, systemImage: "arrow.uturn.backward")
            }

            Button(role: .destructive) {
                onDeletePermanently()
            } label: {
                Label(strings.deletePermanently, systemImage: "trash")
            }
        }
    }
}

struct TrashPreviewPanel: View {
    let item: TrashedNoteTab?
    let size: CGSize
    var language: AppLanguage = .english
    let onRestore: (UUID) -> Void
    let onDeletePermanently: (UUID) -> Void

    @Environment(\.colorScheme) private var colorScheme

    private let bannerHeight: CGFloat = 38

    private var theme: NotchTheme {
        NotchTheme(colorScheme: colorScheme)
    }

    private var strings: AppStrings {
        AppStrings(language: language)
    }

    var body: some View {
        if let item {
            let daysRemaining = NoteStorage.remainingTrashDays(for: item)
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.ink(0.56))

                    Text(strings.trashRetentionBanner(daysRemaining))
                        .font(.system(size: 11))
                        .foregroundStyle(theme.ink(0.64))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 6)

                    Button {
                        onRestore(item.id)
                    } label: {
                        Text(strings.restoreNote)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(theme.inverseInk(0.92))
                            .padding(.horizontal, 10)
                            .frame(height: 24)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(theme.ink(0.88))
                            )
                    }
                    .buttonStyle(.plain)

                    Button {
                        onDeletePermanently(item.id)
                    } label: {
                        Text(strings.deletePermanently)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.red.opacity(0.88))
                            .padding(.horizontal, 9)
                            .frame(height: 24)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(.red.opacity(0.14))
                            )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .frame(width: size.width, height: bannerHeight)
                .background(theme.toolbarBackground)

                Rectangle()
                    .fill(theme.separatorColor)
                    .frame(width: size.width, height: 1)

                ScrollView(.vertical, showsIndicators: true) {
                    Text(item.tab.text)
                        .font(.system(size: 13.5))
                        .foregroundStyle(theme.ink(0.84))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                }
                .frame(width: size.width, height: max(size.height - bannerHeight - 1, 0), alignment: .top)
            }
            .frame(width: size.width, height: size.height, alignment: .top)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "trash")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(theme.ink(0.24))
                Text(strings.trashEmptyTitle)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(theme.ink(0.50))
                Text(strings.trashEmptySubtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.ink(0.36))
            }
            .frame(width: size.width, height: size.height, alignment: .center)
        }
    }
}
