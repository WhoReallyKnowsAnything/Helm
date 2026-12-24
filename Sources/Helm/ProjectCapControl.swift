import SwiftUI

/// The header-bar button for the project cost cap (D-14): `Cap` or `Cap $20.00`, opening a popover with one number
/// field, a Set button and, when a cap is set,
/// a Remove button. It only reports the parsed amount or the removal; the host runs `CapSetter`.
struct ProjectCapControl: View {
    let capUsd: Double?
    let onSet: (Double) -> Void
    /// Why the last Set or Remove did not take, shown beside the button. Nil when it did.
    var failure: String? = nil
    var onRemove: (() -> Void)? = nil
    @State private var isOpen = false
    @State private var text = ""

    /// A positive amount with at most two decimals, a dot or a comma as the separator. Anything else is nil.
    static func parse(_ text: String) -> Double? {
        let plain = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard plain.range(of: #"^[0-9]{1,9}(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil,
              let amount = Double(plain), amount > 0 else { return nil }
        return amount
    }

    static func title(for cap: Double?) -> String {
        cap.map { "Cap $" + CapSetter.amountText($0) } ?? "Cap"
    }

    var body: some View {
        HStack(spacing: Space.sm) {
            if let failure {
                Text(failure).kitType(.meta).foregroundStyle(Ink.waiting).lineLimit(1)
                    .help(failure)
                    .accessibilityLabel("Cap not changed: \(failure)")
            }
            Button {
                text = capUsd.map(CapSetter.amountText) ?? ""
                isOpen = true
            } label: { Text(Self.title(for: capUsd)) }
                .buttonStyle(.kit)
                .accessibilityLabel("Project cost cap")
                .popover(isPresented: $isOpen) {
                    HStack(spacing: Space.sm) {
                        TextField("", text: $text, prompt: Text("dollars").foregroundStyle(Ink.muted))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: Metric.capFieldWidth)
                            .accessibilityLabel("Cap in dollars")
                            .onSubmit(commit)
                        Button(action: commit) { Text("Set") }
                            .buttonStyle(.kitPrimary)
                            .disabled(Self.parse(text) == nil)
                            .accessibilityLabel("Set project cap")
                        if capUsd != nil, let onRemove {
                            Button {
                                isOpen = false
                                onRemove()
                            } label: { Text("Remove") }
                                .buttonStyle(.kit)
                                .accessibilityLabel("Remove project cap")
                        }
                    }
                    .padding(Space.md)
                }
        }
    }

    private func commit() {
        guard let amount = Self.parse(text) else { return }
        isOpen = false
        onSet(amount)
    }
}
