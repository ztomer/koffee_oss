import SwiftUI

struct NotificationsView: View {
    @ObservedObject var appState: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerSection
                reminderSection
                scheduleSection
            }
            .padding(20)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "bell.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(.orange)
                Text("Notifications")
                    .font(.system(size: 22, weight: .bold))
                Spacer()
            }
            Text("Manage reminders and alerts")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(.ultraThinMaterial)
        )
    }

    private var reminderSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("REMINDERS", icon: "alarm")

            reminderSwitch(
                "Enable Reminders", "At your caffeine cutoff and at each planned cup", \.notificationsEnabled
            )
            Divider()
            reminderSwitch(
                "Tolerance Alerts", "When you have had caffeine four days in a row", \.toleranceAlertsEnabled
            )

            if isDenied, isOn(\.notificationsEnabled) || isOn(\.toleranceAlertsEnabled) {
                Divider()
                Button("Open Notification Settings", systemImage: "gear") {
                    NSWorkspace.shared.open(Self.systemSettings)
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(.ultraThinMaterial)
        )
    }

    /// macOS's own page for this app's notifications.
    private static let systemSettings = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
        + "?id=" + (Bundle.main.bundleIdentifier ?? "com.koffee.Koffee"))!

    private var isDenied: Bool { appState.notificationPermission == .denied }

    private func isOn(_ key: WritableKeyPath<UserProfileModel, Bool>) -> Bool {
        appState.profile?[keyPath: key] ?? true
    }

    /// A switch and what it gives, or that macOS lets none of it through. The scheduler follows the profile.
    private func reminderSwitch(
        _ title: String, _ gives: String, _ key: WritableKeyPath<UserProfileModel, Bool>
    ) -> some View {
        Toggle(isOn: Binding(
            get: { isOn(key) },
            set: { newValue in
                guard var profile = appState.profile else { return }
                profile[keyPath: key] = newValue
                try? appState.saveProfile(profile)
            }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                Group {
                    if isDenied, isOn(key) {
                        Label("Not arriving: notifications for Koffee are off in macOS", systemImage: "bell.slash")
                    } else {
                        Text(gives)
                    }
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            }
            // The switches share the card's trailing edge, however long the line beside them.
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
    }

    private var scheduleSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("SCHEDULED", icon: "calendar")

            if isOn(\.notificationsEnabled), !isDenied {
                let reminders = appState.reminders()
                Text(nextNudgeLine(reminders))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                VStack(spacing: 8) {
                    ForEach(reminders) { reminderRow(title: $0.label, time: $0.time) }
                }
            } else {
                Text(isOn(\.notificationsEnabled) ? "Nothing is scheduled while they are off in macOS" : "Enable reminders to see schedule")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 20)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(.ultraThinMaterial)
        )
    }

    private func reminderRow(title: String, time: Date) -> some View {
        HStack(spacing: 12) {
            Circle()
                .fill(.orange)
                .frame(width: 10, height: 10)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                Text(nudgeTime(time).capitalized)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.5))
        )
    }

    private func sectionTitle(_ title: String, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.orange)
            Text(title)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }
}
