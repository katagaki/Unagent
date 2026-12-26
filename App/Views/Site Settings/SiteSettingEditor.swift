import SwiftUI

struct SiteSettingEditor: View {

    @Environment(\.dismiss) var dismiss

    @State var mode: EditorMode

    @Binding var domain: String
    @Binding var userAgent: String
    @Binding var viewport: Viewport?
    @Binding var emulation: Emulation?
    @Binding var shouldSave: Bool
    var onValidate: ((String) -> Bool)?

    @State private var showDuplicateError: Bool = false

    var body: some View {
        NavigationView {
            List {
                Section {
                    TextField(text: $domain) {
                        Text("Shared.DomainName")
                    }
                    .autocorrectionDisabled()
                    .autocapitalization(.none)
                    .disabled(mode == .edit)
                    .foregroundStyle(mode == .edit ? Color.secondary : Color.primary)
                } footer: {
                    Text(verbatim: NSLocalizedString("SiteSettings.DomainName.Example", comment: ""))
                }

                UserAgentEditorSection(
                    userAgent: $userAgent,
                    viewport: $viewport,
                    emulation: $emulation
                )

                ViewportPickerSection(viewport: $viewport)

                EmulationPickerSection(
                    emulation: $emulation,
                    isOptional: true
                )
            }
            .navigationTitle(mode == .new ? "ViewTitle.SiteSettings.New" : "ViewTitle.SiteSettings.Edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if #available(iOS 26.0, *) {
                        Button(role: .cancel) {
                            shouldSave = false
                            dismiss()
                        }
                    } else {
                        Button("Shared.Cancel", role: .cancel) {
                            shouldSave = false
                            dismiss()
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if #available(iOS 26.0, *) {
                        Button(role: .confirm) { save() }
                        .disabled(domain == "" || userAgent == "")
                    } else {
                        Button(action: save) {
                            switch mode {
                            case .new:
                                Text("Shared.Add")
                            case .edit:
                                Text("Shared.Save")
                            }
                        }
                        .disabled(domain == "" || userAgent == "")
                    }
                }
            }
            .alert("Error.DuplicateDomain.Title", isPresented: $showDuplicateError) {
                Button("Shared.OK", role: .cancel) { }
            } message: {
                Text("Error.DuplicateDomain.Message")
            }
        }
    }

    private func save() {
        if mode == .new, let validator = onValidate, validator(domain) {
            showDuplicateError = true
            return
        }
        shouldSave = true
        dismiss()
    }
}
