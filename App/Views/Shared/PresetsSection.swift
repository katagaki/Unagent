import Komponents
import SwiftUI

struct PresetsSection: View {

    @Environment(PresetStore.self) private var presetStore

    var currentUserAgent: () -> String
    var onSelect: (String, Viewport?, Emulation?) -> Void

    var body: some View {
        Section {
            ForEach(presetStore.visibleBuiltInPresets + presetStore.customPresets) { preset in
                // Menus draw the checkmark themselves for toggles and drop custom ones.
                Toggle(isOn: Binding(
                    get: { currentUserAgent() == preset.resolvedUserAgent },
                    set: { _ in onSelect(preset.resolvedUserAgent, preset.viewport, preset.emulation) }
                )) {
                    Label {
                        Text(preset.displayName)
                    } icon: {
                        PresetIconView(preset: preset)
                    }
                }
            }
        } header: {
            ListSectionHeader(text: "Shared.Presets")
                .font(.body)
        }
    }
}
