import SwiftUI
import SwiftData

/// Makes a copy of your data and hands it to the share sheet.
struct BackupSection: View {
    @Environment(\.modelContext) private var context
    @State private var file: URL?
    @State private var failure: String?

    var body: some View {
        Section {
            Button("Make a backup file") {
                do {
                    file = try DataExport.make(context: context).write()
                    failure = nil
                } catch {
                    file = nil
                    failure = "Couldn't make the backup: \(error.localizedDescription)"
                }
            }
            .listRowBackground(ApexColor.cardBg)
            if let file {
                ShareLink(item: file) { Label("Save or send \(file.lastPathComponent)", systemImage: "square.and.arrow.up") }
                    .listRowBackground(ApexColor.cardBg)
            }
        } header: {
            Text("Backup").foregroundStyle(ApexColor.textSecondary)
        } footer: {
            Text(failure ?? "Workouts, meals, weigh-ins, plans and coach memory in one file, unencrypted. Keys, sign-ins and meal photos are left out. Apex can't load a backup back in yet.")
                .foregroundStyle(ApexColor.textSecondary)
        }
    }
}
