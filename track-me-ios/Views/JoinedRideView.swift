import SwiftUI
import MapKit

enum JoinText {
    private static func text(_ values: [String]) -> String {
        let languages = ["en", "de", "es", "fr", "hi", "ja", "zh"]
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        return values[languages.firstIndex(of: language) ?? 0]
    }
    static let join = text(["Join rides", "Fahrten verbinden", "Unir recorridos", "Regrouper les trajets", "राइड जोड़ें", "アクティビティを結合", "合并行程"])
    static let joined = text(["Joined rides", "Verbundene Fahrten", "Recorridos unidos", "Trajets regroupés", "जुड़ी राइड", "結合したアクティビティ", "已合并行程"])
    static let undo = text(["Undo join", "Verbindung aufheben", "Deshacer unión", "Dissocier", "जोड़ना रद्द करें", "結合を解除", "撤销合并"])
    static let error = text(["Couldn’t update these rides. Try again.", "Aktualisierung fehlgeschlagen. Erneut versuchen.", "No se pudo actualizar. Inténtalo de nuevo.", "Échec de la mise à jour. Réessayez.", "अपडेट नहीं हुआ। फिर कोशिश करें।", "更新できません。もう一度お試しください。", "更新失败，请重试。"])
    static let imported = text(["Imported rides don’t count toward progress", "Importierte Fahrten zählen nicht zum Fortschritt", "Los recorridos importados no cuentan para el progreso", "Les trajets importés ne comptent pas pour la progression", "इम्पोर्ट की गई राइड प्रगति में नहीं गिनी जातीं", "インポートした記録は進捗に含まれません", "导入的行程不计入进度"])
    static let credit = text(["Counts %@ toward progress", "%@ zählen zum Fortschritt", "%@ cuentan para el progreso", "%@ comptent pour la progression", "प्रगति में %@ गिने गए", "%@が進捗に加算されます", "%@ 计入进度"])
}

struct JoinedRideView: View {
    let activity: JoinedActivity
    let preview: Bool
    let action: () throws -> Void
    @State private var failed = false
    @State private var sharing = false
    @State private var runs: [[CLLocationCoordinate2D]] = []

    var body: some View {
        List {
            Section {
                Text(HistoryMetricFormat.km(activity.meters / 1000)).font(.title.bold())
                let moving = activity.legs.reduce(Int64(0)) { $0 + $1.aggregateSnapshot.movingDurationMillis }
                Label(Duration.seconds(moving / 1000).formatted(.time(pattern: .hourMinuteSecond)), systemImage: "figure.walk")
                if let start = activity.legs.first?.startTime, let end = activity.legs.last?.endTime {
                    Label(Duration.seconds(end.timeIntervalSince(start)).formatted(.time(pattern: .hourMinuteSecond)), systemImage: "clock")
                }
                if !activity.eligible.isEmpty {
                    Text(String(format: JoinText.credit, HistoryMetricFormat.km(activity.creditedMeters / 1000)))
                }
                if activity.legs.contains(where: { !RideSource.earnsProgress($0.source) }) {
                    Text(JoinText.imported).font(.footnote)
                }
            }
            if !runs.isEmpty {
                Map {
                    ForEach(runs.indices, id: \.self) { index in
                        MapPolyline(coordinates: runs[index])
                            .stroke(BrandColor.primary, lineWidth: 3)
                    }
                }
                .frame(height: 220)
                .listRowInsets(EdgeInsets())
            }
            // Each leg owns its own splits, chart and export. A seam is never interpolated.
            ForEach(Array(activity.legs.enumerated()), id: \.element.id) { index, ride in
                if index > 0 {
                    Label(Duration.milliseconds(activity.gaps[index - 1]).formatted(.time(pattern: .hourMinuteSecond)),
                          systemImage: "pause.circle").foregroundStyle(.secondary)
                }
                if preview {
                    CompactRideSummaryRow(summary: HistoryRideSummary(ride: ride))
                } else {
                    NavigationLink {
                        RideDetailView(ride: ride)
                    } label: {
                        CompactRideSummaryRow(summary: HistoryRideSummary(ride: ride))
                    }
                }
            }
            if !preview {
                Button(LocalizationHelper.localized("Share")) { sharing = true }
            }
            Button(preview ? JoinText.join : JoinText.undo) {
                do { try action() } catch { failed = true }
            }
        }
        .task(id: activity.id) {
            runs = activity.legs.flatMap { ride in
                let points = (ride.points ?? []).sorted { $0.timestamp < $1.timestamp }
                return RideGaps.recordedRuns(points, persona: ride.ridePersona)
                    .filter { $0.count > 1 }
                    .map { $0.map(\.coordinate) }
            }
        }
        .navigationTitle(preview ? JoinText.join : JoinText.joined)
        .sheet(isPresented: $sharing) {
            AggregateExportView(rides: activity.legs) { sharing = false }
        }
        .alert(JoinText.error, isPresented: $failed) {
            Button(LocalizationHelper.localized("OK"), role: .cancel) {}
        }
    }
}
