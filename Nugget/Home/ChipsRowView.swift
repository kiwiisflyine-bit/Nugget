//
//  ChipsRowView.swift
//  Nugget
//
//  Created on 01/07/2026.
//

import SwiftUI

struct ChipsRowView: View {
    var chips: [HomePage.Chip]
    var selectedChip: HomePage.Chip?
    var onChipTap: (HomePage.Chip) -> Void
    var onClearSelection: () -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if selectedChip != nil {
                    Button(action: onClearSelection) {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 32, height: 32)
                            .background(
                                Circle()
                                    .fill(Color(.secondarySystemFill))
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear selected tag")
                }

                ForEach(Array(chips.enumerated()), id: \.offset) { _, chip in
                    let isSelected = selectedChip?.title == chip.title
                    Button(action: { onChipTap(chip) }) {
                        Text(chip.title)
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .lineLimit(1)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(
                                Capsule()
                                    .fill(isSelected ? Color.accentColor : Color(.secondarySystemFill))
                            )
                            .foregroundStyle(isSelected ? Color.white : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, DesignTokens.screenHPadding)
            .padding(.vertical, 8)
        }
    }
}
