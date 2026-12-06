import SwiftUI

/// Top-right avatar button that opens the Profile + settings sheet from
/// any tab. Profile was demoted from the tab bar in the training pivot,
/// which left it reachable only from the Today header — this gives every
/// tab the same one-tap entry by flipping `AppState.showProfile`, which a
/// single app-level sheet observes.
struct ProfileToolbarButton: View {
    @Environment(DataStore.self) private var dataStore
    @Environment(AppState.self) private var appState
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Button {
            Haptics.impact(.light)
            appState.showProfile = true
        } label: {
            ZStack {
                Circle()
                    .fill(AppColor.surfaceSecondary)
                    .overlay {
                        Circle().strokeBorder(AppColor.glassBorder, lineWidth: 0.5)
                    }
                if let data = dataStore.profile.avatarImageData,
                   let uiImage = AvatarImageCache.shared.image(for: data) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .accessibilityIgnoresInvertColors()
                        .scaledToFill()
                        .clipShape(Circle())
                } else {
                    // The avatar circle is fixed, so the glyph stops growing
                    // at xxxLarge; the large content viewer covers the rest.
                    Image(systemName: "person.fill")
                        .font(AppFont.scaled(13, weight: .semibold, in: min(dynamicTypeSize, .xxxLarge)))
                        .foregroundStyle(AppColor.textSecondary)
                }
            }
            .frame(width: 30, height: 30)
            .minimumHitArea()
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.92))
        .accessibilityLabel("Open profile")
        .accessibilityIdentifier("open-profile")
        .accessibilityShowsLargeContentViewer()
    }
}
