import SwiftUI

struct UserAgentEditorSection: View {

    @Binding var userAgent: String
    @Binding var viewport: Viewport?
    @Binding var emulation: Emulation?

    var body: some View {
        Section {
            TextEditor(text: $userAgent)
                .autocorrectionDisabled()
                .autocapitalization(.none)
                .font(.monospaced(.custom("", size: 14.0, relativeTo: .body))())
                .frame(height: 120)
                .scrollIndicators(.never)
            Menu {
                PresetsSection {
                    return userAgent
                } onSelect: { selectedUserAgent, selectedViewport, selectedEmulation in
                    userAgent = selectedUserAgent
                    viewport = selectedViewport
                    emulation = selectedEmulation
                }
            } label: {
                Text("Shared.SelectPreset")
            }
        } header: {
            HStack(alignment: .center) {
                Text("UserAgent")
                Spacer()
                if UIPasteboard.general.hasStrings {
                    Button("Shared.Paste") {
                        if let pasteboardString = UIPasteboard.general.string {
                            userAgent = pasteboardString
                        }
                    }
                    .textCase(.none)
                }
            }
        } footer: {
            Text("About.UserAgent")
        }
    }
}
