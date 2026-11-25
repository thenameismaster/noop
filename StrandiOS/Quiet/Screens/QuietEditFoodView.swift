import SwiftUI

// MARK: - Quiet · Edit a logged meal
//
// One meal's name and figures, prefilled, in the same form as manual entry. Saving keeps when and how
// it was logged; only the numbers change.

struct QuietEditFoodView: View {
    let entry: WeightPlanStore.FoodEntry
    let day: String

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var plan = WeightPlanStore.shared

    @State private var name = ""
    @State private var kcal = ""
    @State private var protein = ""
    @State private var carbs = ""
    @State private var fat = ""
    @State private var loaded = false

    private func number(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }

    private func text(_ value: Double?) -> String {
        value.map { $0 == $0.rounded() ? "\(Int($0))" : String(format: "%.1f", $0) } ?? ""
    }

    private var kcalValue: Int? { number(kcal).flatMap { $0 > 0 ? Int($0.rounded()) : nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            QuietHeaderBar {
                QuietTextButton(title: String(localized: "Cancel")) { dismiss() }
            } trailing: {
                EmptyView()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(String(localized: "Edit meal"))
                        .font(QuietType.label)
                        .tracking(QuietType.labelTracking)
                        .textCase(.uppercase)
                        .foregroundStyle(Quiet.mint)
                        .padding(.top, 12)
                    QuietSentence(text: String(localized: "Fix what it got wrong."), font: QuietType.sentenceLarge)
                        .padding(.top, 10)
                    QuietField(label: String(localized: "What"), text: $name)
                    QuietField(label: String(localized: "Calories"), text: $kcal, unit: "kcal", keyboard: .decimalPad)
                    HStack(spacing: 16) {
                        QuietField(label: String(localized: "Protein"), text: $protein, unit: "g", keyboard: .decimalPad)
                        QuietField(label: String(localized: "Carbs"), text: $carbs, unit: "g", keyboard: .decimalPad)
                        QuietField(label: String(localized: "Fat"), text: $fat, unit: "g", keyboard: .decimalPad)
                    }
                    if let items = entry.items, !items.isEmpty {
                        Text(String(localized: "Changing the calories clears the item breakdown, which described the old figure."))
                            .font(QuietType.caption)
                            .foregroundStyle(Quiet.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 12)
                    }
                }
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            QuietPrimaryButton(title: String(localized: "Save"), enabled: kcalValue != nil) {
                guard let kcalValue else { return }
                plan.updateFood(entry.id, day: day, name: name, kcal: kcalValue, protein: number(protein),
                                carbs: number(carbs), fat: number(fat))
                dismiss()
            }
            .padding(.bottom, 12)
        }
        .padding(.horizontal, Quiet.margin)
        .background(Quiet.ground.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            name = entry.name
            kcal = "\(entry.kcal)"
            protein = text(entry.protein)
            carbs = text(entry.carbs)
            fat = text(entry.fat)
        }
    }
}
