import SwiftUI
import StrandAnalytics
import WhoopStore

// MARK: - Quiet · Train
//
// One number (strain so far), one sentence, one drawing (today's strain on its scale with the target
// marked), then the most recent sessions and the one action: start a workout.

/// One recent session, ready to draw.
private struct QuietSession: Identifiable {
    let id: Int
    let row: WorkoutRow
    let title: String
    let subtitle: String
    let strainText: String?
}

struct QuietTrainView: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @EnvironmentObject private var ble: BLEManager
    @EnvironmentObject private var intelligence: IntelligenceEngine
    @Environment(\.scrollToTopSignal) private var scrollToTopSignal

    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.distanceSystemKey) private var distanceRaw = ""

    @State private var effort100: Double?
    @State private var recovery: Double?
    @State private var sessions: [QuietSession] = []
    @State private var stepsText: String?
    @State private var detail: QuietSession?
    @State private var showLog = false

    private var distanceSystem: UnitSystem {
        UnitPrefs.resolveDistance(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric, override: distanceRaw)
    }

    private var strain: Double? { QuietData.strain21(effort100) }
    private var target: ClosedRange<Double>? { QuietData.strainTarget(recovery: recovery) }

    var body: some View {
        QuietScreen(scrollToTopSignal: scrollToTopSignal, onRefresh: {
            ble.syncNow()
            await repo.refresh()
            await load()
        }) {
            QuietHeaderBar {
                Text(String(localized: "Today"))
            } trailing: {
                if let stepsText { Text(String(localized: "\(stepsText) steps")) }
            }
            QuietHero(label: String(localized: "Strain"), accent: Quiet.amber,
                      value: QuietData.strainText(effort100) ?? "\u{2013}",
                      unit: strain == nil ? nil : String(localized: "of 21"))
                .padding(.top, 20)
            QuietSentence(text: sentence)
                .padding(.top, 16)
            if let strain {
                QuietGauge(value: strain, maximum: 21, target: target, accent: Quiet.amber, maxLabel: "21",
                           targetLabel: target.map {
                               String(localized: "Target \(Int($0.lowerBound)) to \(Int($0.upperBound))")
                           },
                           description: gaugeDescription(strain))
                    .padding(.top, Quiet.blockGap)
            }
            if !sessions.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    QuietSectionLabel(text: String(localized: "Recent"))
                    ForEach(sessions) { session in
                        Button { detail = session } label: {
                            QuietRow(title: session.title, subtitle: session.subtitle) {
                                if let strainText = session.strainText {
                                    Text(strainText)
                                        .font(QuietType.rowValue)
                                        .foregroundStyle(Quiet.textPrimary)
                                        .monospacedDigit()
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, Quiet.blockGap)
            }
            Spacer(minLength: 24)
            QuietTrainActions(onLog: { showLog = true })
                .padding(.bottom, 12)
        }
        .task(id: repo.refreshSeq) { await load() }
        .sheet(item: $detail) { session in
            NavigationStack {
                LedgerWorkoutDetailView(row: session.row)
                    .environmentObject(repo)
                    .environmentObject(profile)
            }
        }
        .sheet(isPresented: $showLog) {
            ManualWorkoutSheet { row, replacing in
                Task {
                    await repo.saveManualWorkout(row, replacing: replacing)
                    await intelligence.analyzeRecent()
                    await load()
                }
            }
        }
    }

    private var sentence: String {
        guard let strain else { return String(localized: "No heart rate yet today.") }
        return QuietVoice.train(.init(strain: strain, target: target, recovery: recovery,
                                      hour: Calendar.current.component(.hour, from: Date()), isToday: true))
    }

    private func gaugeDescription(_ strain: Double) -> String {
        let value = String(format: "%.1f", locale: AppLanguage.activeLocale, strain)
        guard let target else { return String(localized: "Strain today is \(value) on a scale of 0 to 21.") }
        return String(localized: "Strain today is \(value) on a scale of 0 to 21. Your target is \(Int(target.lowerBound)) to \(Int(target.upperBound)).")
    }

    private func load() async {
        effort100 = await QuietData.strainToday(repo: repo, profile: profile).effort100
        // The target follows the recovery Today shows: today's score, else the last scored night.
        recovery = repo.today?.recovery ?? Repository.widgetAnchor(days: repo.days)?.recovery

        let rows = await repo.workoutRows(days: 14)
        sessions = rows.sorted { $0.startTs > $1.startTs }.prefix(3).map { row in
            QuietSession(id: row.startTs, row: row,
                         title: WorkoutSource.displaySport(row.sport),
                         subtitle: subtitle(row),
                         strainText: QuietData.strainText(row.strain))
        }
        let todayKey = repo.today?.day ?? Repository.logicalDayKey(Date())
        stepsText = await QuietData.steps(repo: repo, dayKey: todayKey).map(QuietData.whole)
    }

    private func subtitle(_ row: WorkoutRow) -> String {
        let start = Date(timeIntervalSince1970: TimeInterval(row.startTs))
        let calendar = Calendar.current
        var parts: [String] = []
        if calendar.isDateInToday(start) {
            parts.append(String(localized: "Today"))
        } else if calendar.isDateInYesterday(start) {
            parts.append(String(localized: "Yesterday"))
        } else {
            parts.append(start.formatted(.dateTime.weekday(.wide)))
        }
        let seconds = row.durationS ?? Double(row.endTs - row.startTs)
        if seconds > 0 { parts.append(QuietVoice.duration(seconds / 60)) }
        if let metres = row.distanceM, metres > 0 {
            parts.append(UnitFormatter.distanceFromMeters(metres, system: distanceSystem))
        }
        return parts.joined(separator: ", ")
    }
}

/// Start, return to, or log a workout. A leaf, so the app model's frequent publishes while a workout
/// runs re-render these two controls and not the whole Train screen.
private struct QuietTrainActions: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var profile: ProfileStore
    var onLog: () -> Void

    @State private var showStartSport = false
    @State private var showLive = false

    private var running: Bool { model.activeWorkout != nil }

    var body: some View {
        VStack(spacing: 2) {
            QuietPrimaryButton(title: running ? String(localized: "Return to workout")
                                              : String(localized: "Start workout"),
                               enabled: running || live.connected) {
                if running { showLive = true } else { showStartSport = true }
            }
            QuietTextButton(title: running || live.connected
                            ? String(localized: "Log a past session")
                            : String(localized: "Strap offline. Log a past session"),
                            action: onLog)
        }
        .onChange(of: running) { _, isRunning in
            if isRunning {
                // Let the sport picker finish closing before the live screen opens over it.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { showLive = true }
            } else {
                showLive = false
            }
        }
        .workoutSelectionCover(isPresented: $showStartSport) {
            StartWorkoutSheet { name in model.startWorkout(sport: name) }
        }
        .background(
            Color.clear.fullScreenCover(isPresented: $showLive) {
                QuietLiveWorkoutView(onClose: { showLive = false })
                    .environmentObject(model)
                    .environmentObject(profile)
            }
        )
    }
}
