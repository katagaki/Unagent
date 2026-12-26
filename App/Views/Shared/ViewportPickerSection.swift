import SwiftUI

struct ViewportPickerSection: View {

    @Binding var viewport: Viewport?

    var body: some View {
        Section {
            Picker("Viewport", selection: Binding(
                get: { viewport ?? Viewport.none },
                set: { newValue in
                    viewport = newValue == Viewport.none ? nil : newValue
                }
            )) {
                Text("Default").tag(Viewport.none)
                ForEach(Viewport.allCases.filter { $0 != .none }, id: \.self) { viewportOption in
                    Text(viewportOption.displayName).tag(viewportOption)
                }
            }
        } header: {
            Text("Viewport")
        } footer: {
            Text("About.Viewport")
        }
    }
}
