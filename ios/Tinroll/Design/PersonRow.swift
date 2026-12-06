import ApertureKit
import SwiftUI

/// A person in a list: photo, username and name, with optional controls on the right.
struct PersonRow<Trailing: View>: View {
    var person: UserSummary
    var size: CGFloat = 44
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: Space.m) {
            Avatar(url: person.avatarURL, size: size)
            VStack(alignment: .leading, spacing: 2) {
                UsernameLabel(user: person)
                if let name = person.name, !name.isEmpty, name != person.username {
                    Text(name).font(.subheadline).foregroundStyle(Palette.muted).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            trailing()
        }
        .padding(.vertical, 2)
        .contentShape(.rect)
    }
}

extension PersonRow where Trailing == EmptyView {
    init(person: UserSummary, size: CGFloat = 44) {
        self.init(person: person, size: size) { EmptyView() }
    }
}

extension ImagePipeline {
    /// A picked photo made ready to upload: at most `maxPixelSize` on its long side, as JPEG.
    nonisolated static func jpeg(_ data: Data, maxPixelSize: CGFloat) -> Data? {
        downsample(data, maxPixelSize: maxPixelSize)?.jpegData(compressionQuality: 0.85)
    }
}
