// SPDX-License-Identifier: PolyForm-Strict-1.0.0
// Copyright (c) 2026 ClankerFarm

import SwiftUI

struct ShelfCommandBarView: View {
    @ObservedObject var session: ShelfSession
    @State private var query: String = ""
    @FocusState private var searchFocused: Bool

    private var filteredActions: [ShelfActionID] {
        let available = ShelfService.shared.availableActions(for: session)
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return available }
        return available.filter { action in
            action.title.lowercased().contains(q)
            || action.category.lowercased().contains(q)
            || action.searchKeywords.contains(where: { $0.contains(q) })
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("Perform action…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .focused($searchFocused)
                    .onSubmit {
                        if let first = filteredActions.first {
                            run(first)
                        }
                    }
                Button {
                    session.isCommandBarOpen = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            Divider().opacity(0.4)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if filteredActions.isEmpty {
                        Text("No matching actions")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 18)
                    } else {
                        ForEach(filteredActions) { action in
                            Button {
                                run(action)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: action.systemImage)
                                        .font(.system(size: 11.5))
                                        .frame(width: 16)
                                        .foregroundStyle(.secondary)
                                    Text(action.title)
                                        .font(.system(size: 12))
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .background(Color.primary.opacity(0.001))
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.white.opacity(0.22), lineWidth: 0.75)
        )
        .padding(8)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                searchFocused = true
            }
        }
    }

    private func run(_ action: ShelfActionID) {
        session.isCommandBarOpen = false
        ShelfService.shared.performAction(action, on: session)
    }
}
