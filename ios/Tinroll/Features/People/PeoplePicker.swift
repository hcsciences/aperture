import ApertureKit
import SwiftUI

/// Choosing people to message or send a post to: search by name, or pick from the people you
/// talk to and follow. The chosen ones sit at the top.
struct PeoplePicker: View {
    @Binding var selection: [UserSummary]
    var allowsMany = true

    @Environment(AppModel.self) private var app
    @State private var query = ""
    @State private var results: [UserSummary] = []
    @State private var suggested: [UserSummary] = []

    private var shown: [UserSummary] {
        query.trimmingCharacters(in: .whitespaces).isEmpty ? suggested : results
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.s) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.muted)
                TextField("Search people", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("people-search")
            }
            .padding(Space.m)
            .background(Palette.sunken, in: .rect(cornerRadius: 10))
            .padding(.horizontal, Space.l)
            .padding(.bottom, Space.s)

            if !selection.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: Space.s) {
                        ForEach(selection) { person in
                            Button {
                                selection.removeAll { $0.id == person.id }
                            } label: {
                                Label(person.username, systemImage: "xmark")
                                    .labelStyle(TrailingIcon())
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, Space.m)
                                    .padding(.vertical, 6)
                                    .background(Palette.action.opacity(0.14), in: .capsule)
                                    .foregroundStyle(Palette.action)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove \(person.username)")
                        }
                    }
                    .padding(.horizontal, Space.l)
                }
                .scrollIndicators(.hidden)
                .padding(.bottom, Space.s)
            }

            List(shown) { person in
                let chosen = selection.contains { $0.id == person.id }
                Button {
                    toggle(person)
                } label: {
                    PersonRow(person: person, size: 40) {
                        Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(chosen ? Palette.action : Palette.muted)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen ? .isSelected : [])
                .accessibilityIdentifier("pick-\(person.username)")
            }
            .listStyle(.plain)
        }
        .task { await loadSuggested() }
        .task(id: query) { await search() }
    }

    private func toggle(_ person: UserSummary) {
        if let i = selection.firstIndex(where: { $0.id == person.id }) {
            selection.remove(at: i)
        } else if allowsMany {
            selection.append(person)
        } else {
            selection = [person]
        }
    }

    private func loadSuggested() async {
        guard let service = app.service, let me = app.me else { return }
        let recent = (try? await service.conversations()) ?? []
        let follows = (try? await service.following(of: me.username, offset: 0)) ?? []
        var seen = Set<Int>([me.id])
        var people: [UserSummary] = []
        for person in recent.flatMap(\.participants) + follows where seen.insert(person.id).inserted {
            people.append(person)
        }
        suggested = people
    }

    private func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, let service = app.service else {
            results = []
            return
        }
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        let found = (try? await service.search(q).users) ?? []
        results = found.filter { $0.id != app.me?.id }
    }
}

/// A label with its icon after the text.
private struct TrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.title
            configuration.icon.imageScale(.small)
        }
    }
}
