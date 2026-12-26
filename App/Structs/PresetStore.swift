import Foundation
import SwiftUI

@Observable
class PresetStore {

    private(set) var presets: [Preset] = []

    private let customPresetsKey = "CustomPresets"
    private let hiddenPresetsKey = "HiddenBuiltInPresets"
    private let hiddenPresetsInitializedKey = "HiddenBuiltInPresetsInitialized"

    private(set) var hiddenPresetNames: Set<String> = []
    private var editedPresetIDs: Set<UUID> = []
    private var bundledNames: [UUID: String] = [:]

    init() {
        loadPresets()
    }

    func loadPresets() {
        loadHiddenPresets()
        var allPresets: [Preset] = []

        // Load built-in presets, preferring cached remote presets over bundled ones
        if var builtIn = loadBuiltInPresets() {
            for i in builtIn.indices {
                builtIn[i].isBuiltIn = true
            }
            allPresets.append(contentsOf: builtIn)
        }

        if var custom = BackupManager.decodeStringValue([Preset].self, forKey: customPresetsKey) {
            for i in custom.indices {
                custom[i].isBuiltIn = false
            }
            allPresets.append(contentsOf: custom)
        }

        presets = allPresets
        syncToExtension()
    }

    var builtInPresets: [Preset] {
        presets.filter { $0.isBuiltIn }
    }

    var customPresets: [Preset] {
        presets.filter { !$0.isBuiltIn }
    }

    func addPreset(_ preset: Preset) {
        var newPreset = preset
        newPreset.isBuiltIn = false
        presets.append(newPreset)
        saveCustomPresets()
    }

    func updatePreset(_ preset: Preset) {
        if let index = presets.firstIndex(where: { $0.id == preset.id }) {
            presets[index] = preset
            if preset.isBuiltIn {
                saveBuiltInOverrides(preset)
            } else {
                saveCustomPresets()
            }
        }
    }

    func isEdited(_ preset: Preset) -> Bool {
        editedPresetIDs.contains(preset.id)
    }

    func resetBuiltInPreset(_ preset: Preset) {
        var overrides = PresetUpdater.loadBuiltInOverrides()
        overrides[preset.id.uuidString] = nil
        BackupManager.encodeStringValue(overrides, forKey: PresetUpdater.overridesKey)
        loadPresets()
    }

    func deletePreset(_ preset: Preset) {
        presets.removeAll { $0.id == preset.id }
        if !preset.isBuiltIn {
            saveCustomPresets()
        }
    }

    private func saveCustomPresets() {
        BackupManager.encodeStringValue(customPresets, forKey: customPresetsKey)
        syncToExtension()
    }

    private func saveBuiltInOverrides(_ preset: Preset) {
        var overrides = PresetUpdater.loadBuiltInOverrides()
        overrides[preset.id.uuidString] = preset
        editedPresetIDs.insert(preset.id)
        BackupManager.encodeStringValue(overrides, forKey: PresetUpdater.overridesKey)
        syncToExtension()
    }

    // MARK: - Hidden Built-In Presets

    private static let defaultVisiblePresetNames: Set<String> = [
        "Default (Don't Change)",
        "Safari (iOS)",
        "Safari (macOS)",
        "Microsoft Edge (iOS)",
        "Microsoft Edge (macOS)",
        "Google Chrome (iOS)",
        "Google Chrome (macOS)"
    ]

    private func loadHiddenPresets() {
        if defaults.bool(forKey: hiddenPresetsInitializedKey) {
            if let names = defaults.stringArray(forKey: hiddenPresetsKey) {
                hiddenPresetNames = Set(names)
            }
        } else {
            // First launch: hide all built-in presets except Safari, Edge, and Chrome for iOS/macOS
            if let builtIn = PresetUpdater.loadBundledPresets() {
                let allNames = Set(builtIn.map(\.name))
                hiddenPresetNames = allNames.subtracting(Self.defaultVisiblePresetNames)
            }
            defaults.set(true, forKey: hiddenPresetsInitializedKey)
            saveHiddenPresets()
        }
    }

    private func saveHiddenPresets() {
        defaults.set(Array(hiddenPresetNames), forKey: hiddenPresetsKey)
        syncToExtension()
    }

    func isHidden(_ preset: Preset) -> Bool {
        hiddenPresetNames.contains(bundledName(of: preset))
    }

    func hideBuiltInPreset(_ preset: Preset) {
        hiddenPresetNames.insert(bundledName(of: preset))
        saveHiddenPresets()
    }

    func unhideBuiltInPreset(_ preset: Preset) {
        hiddenPresetNames.remove(bundledName(of: preset))
        saveHiddenPresets()
    }

    // Hidden presets are stored by bundled name, which an edited preset may no longer have.
    private func bundledName(of preset: Preset) -> String {
        bundledNames[preset.id] ?? preset.name
    }

    var visibleBuiltInPresets: [Preset] {
        builtInPresets.filter { !isHidden($0) }
    }

    // MARK: - Remote Preset Updates

    private func loadBuiltInPresets() -> [Preset]? {
        guard var bundled = PresetUpdater.loadBundledPresets() else { return nil }
        let updates = PresetUpdater.loadCachedUpdates() ?? [:]
        let overrides = PresetUpdater.loadBuiltInOverrides()

        editedPresetIDs = []
        for i in bundled.indices {
            bundledNames[bundled[i].id] = bundled[i].name
            if let override = overrides[bundled[i].id.uuidString] {
                editedPresetIDs.insert(bundled[i].id)
                bundled[i] = override
            } else if let updatedUA = updates[bundled[i].name] {
                bundled[i].userAgent = updatedUA
            }
        }

        return bundled
    }

    // MARK: - Extension Sync

    func syncToExtension() {
        let exported = presetsForExtension()
        if let data = try? JSONSerialization.data(withJSONObject: exported),
           let jsonString = String(data: data, encoding: .utf8) {
            defaults.set(jsonString, forKey: "ExtensionPresets")
        }
    }

    private func presetsForExtension() -> [[String: String]] {
        return (visibleBuiltInPresets + customPresets).map { preset in
            var entry: [String: String] = [
                "name": preset.name,
                "userAgent": preset.resolvedUserAgent
            ]
            if !preset.imageName.isEmpty {
                entry["imageName"] = preset.imageName
            }
            if let iconURL = preset.iconURL, !iconURL.isEmpty {
                entry["iconURL"] = iconURL
            }
            if let viewport = preset.viewport, viewport != .none {
                entry["viewport"] = viewport.rawValue
            }
            if let emulation = preset.emulation {
                entry["emulation"] = emulation.rawValue
            }
            return entry
        }
    }
}
