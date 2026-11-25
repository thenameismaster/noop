import SwiftUI
import StrandAnalytics
import WhoopProtocol

// MARK: - Quiet · Live workout
//
// The in-exercise screen: one number (heart rate now), one sentence (the zone and which way it is
// moving), one line (heart rate through the session against the current zone), then time, distance
// or average, and strain so far. No tab bar: mid-effort there is one thing to read.

struct QuietLiveWorkoutView: View {
    let onClose: () -> Void

    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var profile: ProfileStore

    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.distanceSystemKey) private var distanceRaw = ""

    @State private var confirmEnd = false

    private var distanceSystem: UnitSystem {
        UnitPrefs.resolveDistance(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric, override: distanceRaw)
    }

    private var workout: AppModel.ActiveWorkout? { model.activeWorkout }
    private var zoneSet: HRZoneSet { profile.hrZoneSet }
    private var zone: Int { model.bpm.map { zoneSet.zoneNumber(forBPM: Double($0)) } ?? 0 }

    /// The current zone's bounds in beats per minute, when the wearer is in one.
    private var zoneBand: ClosedRange<Double>? {
        guard zone >= 1, zone <= zoneSet.zones.count else { return nil }
        let bounds = zoneSet.zones[zone - 1]
        return bounds.lower <= bounds.upper ? bounds.lower...bounds.upper : nil
    }

    /// The session's heart rate, thinned to at most 120 points so a long session draws as fast as a
    /// short one.
    private var trace: [Double?] {
        let samples = workout?.samples ?? []
        guard samples.count > 120 else { return samples.map { Double($0.bpm) } }
        let stride = Double(samples.count) / 120
        return (0..<120).map { Double(samples[min(samples.count - 1, Int(Double($0) * stride))].bpm) }
    }

    private var sentence: String {
        let recent = (workout?.samples ?? []).suffix(60).map(\.bpm)
        return QuietVoice.live(zone: zone, trend: QuietVoice.liveTrend(recentBPM: Array(recent)),
                               paused: workout?.isPaused == true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            QuietHeaderBar {
                HStack(spacing: 8) {
                    Circle().fill(workout?.isPaused == true ? Quiet.textSecondary : Quiet.amber)
                        .frame(width: 6, height: 6)
                    Text(workout.map { WorkoutSource.displaySport($0.sport) } ?? String(localized: "Workout"))
                }
            } trailing: {
                QuietTextButton(title: String(localized: "Hide"), action: onClose)
            }
            QuietHero(label: String(localized: "Heart rate"), accent: Quiet.amber,
                      value: model.bpm.map { "\($0)" } ?? "\u{2013}",
                      unit: model.bpm == nil ? nil : "bpm", size: 160)
                .padding(.top, 40)
            QuietSentence(text: sentence)
                .padding(.top, 16)
            if trace.count >= 2 {
                VStack(alignment: .leading, spacing: 8) {
                    QuietLineChart(values: trace, band: zoneBand, accent: Quiet.amber, height: 84,
                                   description: String(localized: "Heart rate through this session so far."))
                    QuietChartCaption(left: String(localized: "Start"),
                                      right: zoneBand.map {
                                          String(localized: "Zone \(zone), \(Int($0.lowerBound.rounded())) to \(Int($0.upperBound.rounded()))")
                                      })
                }
                .padding(.top, 30)
            }
            Spacer(minLength: 24)
            strip
            HStack(spacing: 12) {
                QuietSecondaryButton(title: workout?.isPaused == true ? String(localized: "Resume")
                                                                      : String(localized: "Pause")) {
                    model.toggleWorkoutPause()
                }
                QuietPrimaryButton(title: String(localized: "End")) { confirmEnd = true }
            }
            .padding(.top, 24)
            .padding(.bottom, 20)
        }
        .padding(.horizontal, Quiet.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Quiet.ground.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .confirmationDialog(String(localized: "End this workout?"), isPresented: $confirmEnd, titleVisibility: .visible) {
            Button(String(localized: "End and save")) {
                model.endWorkout()
                onClose()
            }
            Button(String(localized: "Discard"), role: .destructive) {
                model.discardWorkout()
                onClose()
            }
            Button(String(localized: "Keep going"), role: .cancel) {}
        }
        .onChange(of: model.activeWorkout == nil) { _, ended in
            if ended { onClose() }
        }
    }

    private var strip: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            QuietLiveStrip(recorder: model.gpsRecorder,
                           elapsed: workout?.elapsed(at: context.date) ?? 0,
                           averageHR: workout?.avgHr ?? 0,
                           strainText: QuietData.strainText(workout?.liveStrain) ?? "\u{2013}",
                           distanceSystem: distanceSystem)
        }
    }
}

/// The three live figures. Observes the GPS recorder itself, because a change inside that nested
/// object does not refresh a view that only watches the app model.
private struct QuietLiveStrip: View {
    @ObservedObject var recorder: GpsWorkoutRecorder
    let elapsed: TimeInterval
    let averageHR: Int
    let strainText: String
    let distanceSystem: UnitSystem

    private var clock: String {
        let total = max(0, Int(elapsed))
        let hours = total / 3600, minutes = (total % 3600) / 60, seconds = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
                         : String(format: "%d:%02d", minutes, seconds)
    }

    var body: some View {
        let second: QuietStripItem = recorder.isRecording && recorder.pointCount > 0
            ? QuietStripItem(value: UnitFormatter.distanceFromMeters(recorder.distanceM, system: distanceSystem),
                             label: String(localized: "Distance"))
            : QuietStripItem(value: averageHR > 0 ? "\(averageHR)" : "\u{2013}",
                             label: String(localized: "Average bpm"))
        QuietStrip(items: [
            QuietStripItem(value: clock, label: String(localized: "Time")),
            second,
            QuietStripItem(value: strainText, label: String(localized: "Strain so far")),
        ])
    }
}
