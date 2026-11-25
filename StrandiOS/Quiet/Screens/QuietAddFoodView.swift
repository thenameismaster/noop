import PhotosUI
import SwiftUI

// MARK: - Quiet · Add food
//
// Three ways in, and a shortcut: take a picture (Claude estimates the meal), scan a barcode (a
// packaged food from its label), or search (past meals first, then Claude from a description). Under
// them, the meals logged most often, each one tap and no request.
//
// The photo path asks for another view when Claude is not confident, up to three photos, and always
// shows the estimate for a tap before anything is logged.

struct QuietAddFoodView: View {
    let day: String

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var plan = WeightPlanStore.shared

    private enum Stage: Equatable {
        case menu, search, manual, key, needMore, review, product
        case working(String)
        case message(String)
    }

    /// What to carry on with once a key has been saved.
    private enum Pending {
        case camera
        case image(UIImage)
        case ask(String)
    }

    @State private var stage: Stage = .menu
    @State private var photos: [Data] = []
    @State private var estimate: FoodAIEstimate?
    @State private var portion = 1
    @State private var product: FoodProduct?
    @State private var grams = ""
    @State private var query = ""
    @State private var keyDraft = ""
    @State private var manualName = ""
    @State private var manualKcal = ""
    @State private var manualProtein = ""
    @State private var manualCarbs = ""
    @State private var manualFat = ""
    @State private var showCamera = false
    @State private var showScanner = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var pending: Pending?
    @State private var hasKey = FoodAIKeyStore.hasKey
    @State private var work: Task<Void, Never>?

    private static let portionScales: [Double] = [0.5, 1, 1.5, 2]
    private var scale: Double { Self.portionScales[min(max(portion, 0), Self.portionScales.count - 1)] }

    private func number(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }

    // MARK: Body

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            QuietHeaderBar {
                QuietTextButton(title: stage == .menu ? String(localized: "Close") : String(localized: "Back"),
                                action: back)
            } trailing: {
                EmptyView()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            footer
        }
        .padding(.horizontal, Quiet.margin)
        .background(Quiet.ground.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .fullScreenCover(isPresented: $showCamera) {
            QuietCameraPicker(onImage: { image in
                showCamera = false
                add(image)
            }, onCancel: { showCamera = false })
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showScanner) { scanner }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                pickerItem = nil
                guard let data, let image = UIImage(data: data) else { return }
                guard hasKey else {
                    pending = .image(image)
                    stage = .key
                    return
                }
                add(image)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch stage {
        case .menu: menu
        case .search: search
        case .manual: manual
        case .key: keyEntry
        case .needMore: needMore
        case .review: review
        case .product: productAmount
        case .working(let label):
            QuietSentence(text: label, font: QuietType.sentenceLarge)
                .padding(.top, 12)
            ProgressView()
                .tint(Quiet.textSecondary)
                .padding(.top, 24)
        case .message(let text):
            QuietSentence(text: text, font: QuietType.sentence)
                .padding(.top, 12)
        }
    }

    @ViewBuilder
    private var footer: some View {
        switch stage {
        case .review:
            QuietPrimaryButton(title: String(localized: "Log"), action: logEstimate)
            QuietTextButton(title: photos.isEmpty ? String(localized: "Enter it yourself")
                                                  : String(localized: "Add another photo")) {
                if photos.isEmpty { prefillManual(); stage = .manual } else { startPhoto() }
            }
            .frame(maxWidth: .infinity)
        case .needMore:
            QuietPrimaryButton(title: String(localized: "Take another photo")) { startPhoto() }
            QuietTextButton(title: String(localized: "Log it as it is")) { stage = .review }
                .frame(maxWidth: .infinity)
        case .product:
            QuietPrimaryButton(title: String(localized: "Log"),
                               enabled: (number(grams) ?? 0) > 0, action: logProduct)
                .padding(.bottom, 12)
        case .manual:
            QuietPrimaryButton(title: String(localized: "Log"),
                               enabled: (number(manualKcal) ?? 0) > 0, action: logManual)
                .padding(.bottom, 12)
        case .key:
            QuietPrimaryButton(title: String(localized: "Save key"),
                               enabled: !keyDraft.trimmingCharacters(in: .whitespaces).isEmpty, action: saveKey)
            if hasKey {
                QuietTextButton(title: String(localized: "Remove the saved key")) {
                    FoodAIKeyStore.clear()
                    hasKey = FoodAIKeyStore.hasKey
                }
                .frame(maxWidth: .infinity)
            } else {
                Color.clear.frame(height: 12)
            }
        case .message:
            QuietPrimaryButton(title: String(localized: "Back to the list")) {
                reset()
                stage = .menu
            }
            .padding(.bottom, 12)
        case .menu, .search, .working:
            EmptyView()
        }
    }

    // MARK: Menu

    @ViewBuilder
    private var menu: some View {
        let frequent = plan.frequentFoods()
        QuietSentence(text: String(localized: "What did you eat?"), font: QuietType.sentenceLarge)
            .padding(.top, 12)
        VStack(spacing: 0) {
            action(String(localized: "Take a picture"),
                   String(localized: "Claude estimates the meal from a photo"), rule: false) { startPhoto() }
            action(String(localized: "Scan a barcode"),
                   String(localized: "Packaged food, from its label")) { startScan() }
            action(String(localized: "Search or describe"),
                   String(localized: "Your past meals, or ask Claude")) { stage = .search }
        }
        .padding(.top, 20)
        if !frequent.isEmpty {
            QuietSectionLabel(text: String(localized: "Frequent"))
                .padding(.top, 26)
            ForEach(frequent) { food in
                Button {
                    plan.repeatFood(food, day: day)
                    dismiss()
                } label: {
                    QuietRow(title: food.name,
                             subtitle: food.protein.map { String(localized: "\(Int($0.rounded())) g protein") }) {
                        QuietRowValue(text: String(localized: "\(food.kcal.formatted()) kcal"), secondary: true)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        HStack(spacing: 16) {
            PhotosPicker(selection: $pickerItem, matching: .images) {
                Text(String(localized: "Choose a photo"))
                    .font(QuietType.secondary)
                    .foregroundStyle(Quiet.textSecondary)
                    .frame(minHeight: Quiet.minTap)
            }
            QuietTextButton(title: String(localized: "Enter it yourself")) { stage = .manual }
            Spacer(minLength: 0)
            QuietTextButton(title: hasKey ? String(localized: "Claude key") : String(localized: "Add Claude key")) {
                stage = .key
            }
        }
        .padding(.top, 18)
    }

    private func action(_ title: String, _ subtitle: String, rule: Bool = true,
                        _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            QuietRow(title: title, subtitle: subtitle, showsRule: rule) {
                Text("\u{203A}")
                    .font(QuietType.body)
                    .foregroundStyle(Quiet.textSecondary)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: Search

    @ViewBuilder
    private var search: some View {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = plan.matchingFoods(query)
        QuietField(label: String(localized: "Search or describe"), text: $query,
                   placeholder: String(localized: "Two eggs and toast"), onSubmit: { ask(query) })
        if !matches.isEmpty {
            QuietSectionLabel(text: String(localized: "Your meals"))
                .padding(.top, 22)
            ForEach(matches) { food in
                Button {
                    plan.repeatFood(food, day: day)
                    dismiss()
                } label: {
                    QuietRow(title: food.name) {
                        QuietRowValue(text: String(localized: "\(food.kcal.formatted()) kcal"), secondary: true)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        if !trimmed.isEmpty {
            action(String(localized: "Ask Claude"), String(localized: "Estimate \u{201C}\(trimmed)\u{201D}")) { ask(query) }
                .padding(.top, matches.isEmpty ? 14 : 0)
        }
    }

    // MARK: Review

    @ViewBuilder
    private var review: some View {
        if let estimate {
            let kcal = Double(estimate.totalKcal) * scale
            QuietHero(label: photos.isEmpty ? String(localized: "Estimate") : String(localized: "From your photo"),
                      accent: Quiet.mint, value: QuietData.whole(kcal), unit: "kcal", size: 104)
                .padding(.top, 12)
            QuietSentence(text: estimate.mealName)
                .padding(.top, 16)
            QuietChartCaption(left: confidenceWord(estimate.confidence),
                              right: macroLine(protein: estimate.totalProteinG * scale,
                                               carbs: estimate.totalCarbsG.map { $0 * scale },
                                               fat: estimate.totalFatG.map { $0 * scale }))
                .padding(.top, 10)
            QuietChoiceRow(options: [String(localized: "Half"), String(localized: "As is"),
                                     "1.5\u{00D7}", String(localized: "Double")],
                           selection: $portion)
                .padding(.top, 10)
            VStack(spacing: 0) {
                ForEach(Array(estimate.items.enumerated()), id: \.offset) { _, item in
                    QuietRow(title: item.name, subtitle: item.portion) {
                        QuietRowValue(text: QuietData.whole(Double(item.kcal) * scale), secondary: true)
                    }
                }
            }
            .padding(.top, 6)
        }
    }

    private func confidenceWord(_ confidence: Double) -> String {
        if confidence >= 0.8 { return String(localized: "A confident estimate") }
        if confidence >= 0.6 { return String(localized: "A fair estimate") }
        return String(localized: "A rough estimate")
    }

    @ViewBuilder
    private var needMore: some View {
        QuietSentence(text: String(localized: "One more photo would help."), font: QuietType.sentenceLarge)
            .padding(.top, 12)
        if let estimate {
            VStack(spacing: 0) {
                ForEach(Array(estimate.photoRequests.enumerated()), id: \.offset) { index, request in
                    QuietRow(title: request, showsRule: index > 0) { EmptyView() }
                }
            }
            .padding(.top, 16)
            QuietChartCaption(left: String(localized: "So far, about \(estimate.totalKcal.formatted()) kcal"))
                .padding(.top, 12)
        }
    }

    // MARK: Barcode

    @ViewBuilder
    private var productAmount: some View {
        if let product {
            let amount = number(grams) ?? 0
            QuietHero(label: String(localized: "Barcode"), accent: Quiet.mint,
                      value: product.kcal(grams: amount).map { $0.formatted() } ?? "\u{2013}",
                      unit: "kcal", size: 104)
                .padding(.top, 12)
            QuietSentence(text: product.brand.map { "\(product.name), \($0)" } ?? product.name)
                .padding(.top, 16)
            QuietField(label: String(localized: "Amount"), text: $grams, unit: "g", keyboard: .decimalPad)
            QuietChartCaption(
                left: product.kcalPer100g.map { String(localized: "\(Int($0.rounded())) kcal per 100 g") } ?? "",
                right: macroLine(protein: product.protein(grams: amount), carbs: product.carbs(grams: amount),
                                 fat: product.fat(grams: amount)))
                .padding(.top, 10)
        }
    }

    private var scanner: some View {
        VStack(alignment: .leading, spacing: 0) {
            QuietHeaderBar {
                QuietTextButton(title: String(localized: "Cancel")) { showScanner = false }
            } trailing: {
                Text(String(localized: "Point at the barcode"))
            }
            .padding(.horizontal, Quiet.margin)
            QuietBarcodeScanner(onCode: scanned)
                .ignoresSafeArea(edges: .bottom)
        }
        .background(Quiet.ground.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }

    // MARK: Manual and key

    @ViewBuilder
    private var manual: some View {
        QuietSentence(text: String(localized: "Enter it yourself."), font: QuietType.sentenceLarge)
            .padding(.top, 12)
        QuietField(label: String(localized: "What"), text: $manualName,
                   placeholder: String(localized: "Chicken and rice"))
        QuietField(label: String(localized: "Calories"), text: $manualKcal, unit: "kcal", keyboard: .decimalPad)
        HStack(spacing: 16) {
            QuietField(label: String(localized: "Protein"), text: $manualProtein, unit: "g", keyboard: .decimalPad)
            QuietField(label: String(localized: "Carbs"), text: $manualCarbs, unit: "g", keyboard: .decimalPad)
            QuietField(label: String(localized: "Fat"), text: $manualFat, unit: "g", keyboard: .decimalPad)
        }
        Text(String(localized: "Protein, carbs and fat are optional."))
            .font(QuietType.caption)
            .foregroundStyle(Quiet.textSecondary)
            .padding(.top, 8)
    }

    /// "32 g protein · 40 g carbs · 12 g fat", leaving out what is not known.
    private func macroLine(protein: Double?, carbs: Double?, fat: Double?) -> String {
        QuietVoice.macros(protein: protein, carbs: carbs, fat: fat)
    }

    @ViewBuilder
    private var keyEntry: some View {
        QuietSentence(text: String(localized: "Your Claude key."), font: QuietType.sentenceLarge)
            .padding(.top, 12)
        Text(String(localized: "Photos and descriptions you send from here go to Anthropic's Claude, using your own API key. Nothing else leaves this iPhone. The key is kept in the iPhone's Keychain, never in a file."))
            .font(QuietType.body)
            .foregroundStyle(Quiet.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 14)
        QuietField(label: hasKey ? String(localized: "Replace the saved key") : String(localized: "API key"),
                   text: $keyDraft, placeholder: "sk-ant-", secure: true)
        Text(String(localized: "Create one in the Claude Console, under API keys."))
            .font(QuietType.caption)
            .foregroundStyle(Quiet.textSecondary)
            .padding(.top, 10)
    }

    // MARK: Actions

    private func back() {
        work?.cancel()
        if stage == .menu {
            dismiss()
        } else {
            reset()
            stage = .menu
        }
    }

    private func reset() {
        photos = []
        estimate = nil
        portion = 1
        product = nil
        pending = nil
    }

    private func startPhoto() {
        guard hasKey else {
            pending = .camera
            stage = .key
            return
        }
        if QuietCameraPicker.isAvailable {
            showCamera = true
        } else {
            stage = .message(String(localized: "This device has no camera. Choose a photo instead."))
        }
    }

    private func add(_ image: UIImage) {
        guard let data = QuietPhoto.jpeg(image) else {
            stage = .message(String(localized: "That photo couldn't be read. Try another."))
            return
        }
        photos.append(data)
        let all = photos
        run(String(localized: "Reading your photo.")) { try await FoodAI.estimate(input: .photos(all)) }
    }

    private func ask(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard hasKey else {
            pending = .ask(trimmed)
            stage = .key
            return
        }
        photos = []
        run(String(localized: "Working it out.")) { try await FoodAI.estimate(input: .text(trimmed)) }
    }

    private func run(_ label: String, _ operation: @escaping () async throws -> FoodAIEstimate) {
        stage = .working(label)
        work?.cancel()
        work = Task {
            do {
                let result = try await operation()
                guard !Task.isCancelled else { return }
                estimate = result
                portion = 1
                stage = !photos.isEmpty && result.wantsAnotherPhoto(photosSoFar: photos.count) ? .needMore : .review
            } catch {
                guard !Task.isCancelled else { return }
                hasKey = FoodAIKeyStore.hasKey
                stage = .message((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    private func startScan() {
        if QuietBarcodeScanner.isSupported {
            showScanner = true
        } else {
            stage = .message(String(localized: "Barcode scanning needs the camera. Allow it in Settings, or take a picture of the label instead."))
        }
    }

    private func scanned(_ code: String) {
        showScanner = false
        if let cached = plan.products[code] {
            show(cached)
            return
        }
        stage = .working(String(localized: "Looking it up."))
        work?.cancel()
        work = Task {
            let found = try? await OpenFoodFacts.lookup(barcode: code)
            guard !Task.isCancelled else { return }
            if let found {
                plan.cacheProduct(found)
                show(found)
            } else {
                stage = .message(String(localized: "That barcode isn't in the food database. Take a picture of the label instead."))
            }
        }
    }

    private func show(_ found: FoodProduct) {
        product = found
        grams = QuietData.whole(found.defaultGrams).replacingOccurrences(of: ",", with: "")
        stage = .product
    }

    private func logEstimate() {
        guard let estimate else { return }
        let items = estimate.items.map {
            FoodAIItem(name: $0.name, portion: $0.portion,
                       kcal: Int((Double($0.kcal) * scale).rounded()), proteinG: $0.proteinG * scale,
                       carbsG: $0.carbsG.map { $0 * scale }, fatG: $0.fatG.map { $0 * scale })
        }
        plan.addFood(name: estimate.mealName, kcal: Int((Double(estimate.totalKcal) * scale).rounded()),
                     protein: estimate.totalProteinG * scale, carbs: estimate.totalCarbsG.map { $0 * scale },
                     fat: estimate.totalFatG.map { $0 * scale }, day: day, items: items,
                     source: photos.isEmpty ? "search" : "photo")
        dismiss()
    }

    private func logProduct() {
        guard let product, let amount = number(grams), amount > 0, let kcal = product.kcal(grams: amount) else { return }
        plan.addFood(name: product.brand.map { "\(product.name), \($0)" } ?? product.name, kcal: kcal,
                     protein: product.protein(grams: amount), carbs: product.carbs(grams: amount),
                     fat: product.fat(grams: amount), day: day, source: "barcode")
        dismiss()
    }

    private func prefillManual() {
        guard let estimate else { return }
        manualName = estimate.mealName
        manualKcal = "\(Int((Double(estimate.totalKcal) * scale).rounded()))"
        manualProtein = "\(Int((estimate.totalProteinG * scale).rounded()))"
        manualCarbs = estimate.totalCarbsG.map { "\(Int(($0 * scale).rounded()))" } ?? ""
        manualFat = estimate.totalFatG.map { "\(Int(($0 * scale).rounded()))" } ?? ""
    }

    private func logManual() {
        guard let kcal = number(manualKcal), kcal > 0 else { return }
        plan.addFood(name: manualName, kcal: Int(kcal.rounded()), protein: number(manualProtein),
                     carbs: number(manualCarbs), fat: number(manualFat), day: day,
                     source: "manual")
        dismiss()
    }

    private func saveKey() {
        guard FoodAIKeyStore.save(keyDraft) else {
            stage = .message(String(localized: "The key couldn't be saved to the Keychain."))
            return
        }
        keyDraft = ""
        hasKey = FoodAIKeyStore.hasKey
        let next = pending
        pending = nil
        stage = .menu
        switch next {
        case .camera: startPhoto()
        case .image(let image): add(image)
        case .ask(let text): ask(text)
        case nil: break
        }
    }
}
