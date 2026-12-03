import SwiftUI

enum SlashCommand: Hashable {
    case page
    case block(BlockKind)

    var title: String {
        switch self {
        case .page: "Page"
        case .block(let kind): kind.menuTitle
        }
    }

    var systemImage: String {
        switch self {
        case .page: "doc"
        case .block(let kind): kind.systemImage
        }
    }

    var keywords: [String] {
        switch self {
        case .page: ["new page", "subpage"]
        case .block(let kind): kind.menuKeywords
        }
    }
}

struct SlashCommandMenu: View {
    let filter: String
    let selectedIndex: Int
    let onSelect: (SlashCommand) -> Void

    static func options(matching filter: String) -> [SlashCommand] {
        let query = filter.lowercased()
        let blocks = BlockKind.allCases.map(SlashCommand.block)
        guard !query.isEmpty else { return blocks + [.page] }
        let all: [SlashCommand] = [.page] + blocks.filter { $0 != .block(.paragraph) }
        return all.filter { command in
            command.title.lowercased().contains(query) || command.keywords.contains { $0.contains(query) }
        }
    }

    private var options: [SlashCommand] {
        Self.options(matching: filter)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Blocks")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 4)

            if options.isEmpty {
                Text("No results")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(12)
            } else {
                ForEach(Array(options.enumerated()), id: \.element) { index, command in
                    Button {
                        onSelect(command)
                    } label: {
                        Label(command.title, systemImage: command.systemImage)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background {
                                if index == selectedIndex {
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(Color.accentColor.opacity(0.2))
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 4)
                    #if os(macOS)
                    .background(.quaternary.opacity(0.001))
                    #endif
                }
            }
        }
        .frame(width: 260, alignment: .leading)
        #if os(macOS)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .shadow(radius: 8, y: 4)
        #else
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
        #endif
    }
}
