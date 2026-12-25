import SwiftUI
import Charts
import AppKit
import Foundation
import LiquidContainer
import UserNotifications
import GRDB
import os

extension Notification.Name {
    static let addDose = Notification.Name("addDose")
    static let skipNext = Notification.Name("skipNext")
    static let takeNext = Notification.Name("takeNext")
}

/// The app's trace file, or nil where there must be none: a test host and a render write nothing
/// outside their own scratch (KO.DEBUGLOGDISK). Both used to append to this file, which every run on
/// the machine shares with the user's own app.
let debugLogURL: URL? = DatabaseManager.usesScratchDatabase ? nil : URL(fileURLWithPath: "/tmp/koffee.log")

func debugLog(_ msg: String) {
    if let debugLogURL {
        let line = Data("[\(ISO8601DateFormatter().string(from: Date()))] \(msg)\n".utf8)
        if let handle = try? FileHandle(forWritingTo: debugLogURL) {
            handle.seekToEndOfFile()
            handle.write(line)
            try? handle.close()
        } else {
            try? line.write(to: debugLogURL)
        }
    }

    // The live copy goes to unified logging at debug level, not to a console stream. It used to be
    // echoed on stderr, which put the app's whole trace (`caffeineAtBedtime = ...`, about forty
    // lines a surface) into every render's console, where a script expects only a refusal to speak
    // (KO.RENDERSTDOUT, RenderConsoleTests). Debug level is not persisted and costs nothing until a
    // reader asks: `log stream --level debug --predicate 'subsystem == "com.koffee.Koffee"'`.
    debugLogger.debug("\(msg, privacy: .public)")
}

/// The app's unified-logging channel for `debugLog`. Named by the bundle identifier the app ships
/// under rather than read from `Bundle.main`, so the predicate above holds under the test host too.
let debugLogger = Logger(subsystem: "com.koffee.Koffee", category: "debug")

class KoffeeWindow: NSWindow {
    var physicsEngine: LiquidPhysicsEngine?
    private var lastPosition: NSPoint?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        if let last = lastPosition {
            let dx = frameRect.origin.x - last.x
            if let engine = physicsEngine, abs(dx) > 0.5 {
                engine.containerAccelX += dx * 0.1
            }
        }
        lastPosition = frameRect.origin
        super.setFrame(frameRect, display: flag)
    }

    /// The app's window as it opens, with nothing in it yet.
    static func forApp() -> KoffeeWindow {
        let window = KoffeeWindow(
            contentRect: NSRect(origin: .zero, size: WindowGeometry.atFirstStart),
            styleMask: [.closable, .miniaturizable, .resizable, .titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = ""
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.center()
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = NSColor.clear
        window.hasShadow = true
        return window
    }

    /// Puts a view in the window, and with it the window's smallest size.
    ///
    /// The size belongs to the view because the hosting view writes the window's limits from what is in it:
    /// `minSize` and `maxSize` set on the window were gone the moment a view was shown, and it shrank to
    /// 832 by 337 (KO.SMALLESTWINDOW).
    func show(_ view: some View) {
        let smallest = WindowGeometry.smallest
        contentView = NSHostingView(rootView: view.frame(minWidth: smallest.width, minHeight: smallest.height))
    }
}

@MainActor
struct LoadingPlaceholderView: View {
    var body: some View {
        VStack(spacing: 16) {
            ProgressView()
                .scaleEffect(1.5)
            Text("Loading Koffee...")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

class AppDelegate: NSObject, NSApplicationDelegate {
    var window: KoffeeWindow!
    private var menuBarController: MenuBarManager?
    private var appState: AppState!
    private var figureClock: FigureClock?
    private var reminderScheduler: ReminderScheduler?

    func applicationDidFinishLaunching(_ notification: Notification) {
        window = KoffeeWindow.forApp()

        // Show window immediately with placeholder
        window.show(LoadingPlaceholderView())
        window.makeKeyAndOrderFront(nil)

        menuBarController = MenuBarManager()
        menuBarController?.setup()
        menuBarController?.updateStatus(.empty)

        Task { @MainActor in
            do {
                debugLog("STEP 1: Opening database...")
                try await DatabaseManager.shared.open()
                debugLog("STEP 1: Database opened successfully")

                let db = DatabaseManager.shared.queue()
                debugLog("STEP 2: Got database queue")

                // Seed beverages first (before creating repos)
                let beverageModels = BeverageManager.shared.beverages.map { b in
                    BeverageModel(id: b.id.uuidString, name: b.name, caffeineMg: b.caffeineMg, category: b.category, icon: b.icon)
                }
                try await db.write { db in
                    for model in beverageModels {
                        try model.insert(db, onConflict: .replace)
                    }
                }
                debugLog("STEP 3: Seeded beverages")

                // Roll the stored profile onto today rather than replacing it (L1, Phase 0c).
                //
                // The dates have to be today's — `refreshDailyPlan` places the plan's first item
                // AT `wakeTime` — but only the dates. Deleting the row here also reset wake time,
                // sleep time, sensitivity, metabolism, weight and stack compounds on every launch,
                // and on every test run, because this process is also the test host.
                //
                // `DateHelper.now`, like every other "today" in the app: a render's launch path rolls
                // onto the instant the render is composed at, not onto the wall clock it is drawn at.
                let now = DateHelper.now
                let hadProfile = try await db.read { db in
                    try UserProfileModel.fetchOne(db) != nil
                }
                try await db.write { db in
                    try ProfileDayRoll.store(in: db, day: now)
                }

                debugLog("STEP 4: Profile stored, existing=\(hadProfile)")

                // Now create repos - they'll read initial values from DB
                let beverageRepo = BeverageRepository(db: db)
                debugLog("STEP 5: Created beverageRepo, beverages=\(beverageRepo.beverages.count)")

                let profileRepo = UserProfileRepository(db: db)
                debugLog("STEP 6: Created profileRepo, profile=\(profileRepo.profile != nil)")

                let doseRepo = DoseRepository(db: db)
                debugLog("STEP 7: Created doseRepo, doses=\(doseRepo.doses.count)")

                let planRepo = DailyPlanRepository(db: db)
                debugLog("STEP 11: Created planRepo")

                appState = AppState(
                    profileRepo: profileRepo,
                    doseRepo: doseRepo,
                    beverageRepo: beverageRepo,
                    planRepo: planRepo
                )
                menuBarController?.bind(appState: appState)
                debugLog("STEP 13: AppState created, profile=\(appState.profile != nil), doses=\(appState.doses.count)")

                try appState.refreshDailyPlan()
                debugLog("STEP 13: Daily plan refreshed, plan items: \(appState.dailyPlanItems.count)")

                figureClock = FigureClock(appState: appState)
                if let centre = SystemReminderCentre.forApp() {
                    reminderScheduler = ReminderScheduler(appState: appState, centre: centre, told: StoredToldRun())
                }

                for item in appState.dailyPlanItems {
                    debugLog("  PLAN ITEM: \(item.id) \(item.compoundName) \(item.dayKey)")
                }

                await MainActor.run {
                    debugLog("STEP 14: Calling setupWindowContent()...")
                    setupWindowContent()
                    debugLog("STEP 14: setupWindowContent() completed")
                }

                debugLog("INITIALIZATION COMPLETE")
            } catch {
                debugLog("Failed to initialize app at step: \(error)")
            }
        }
    }

    @MainActor
    private func setupWindowContent() {
        debugLog("setupWindowContent: appState is \(appState != nil ? "not nil" : "nil")")
        if let appState = appState {
            debugLog("setupWindowContent: profile=\(appState.profile != nil), doses=\(appState.doses.count), beverages=\(appState.beverages.count)")
        }
        let physicsEngine = SharedPhysicsEngine()

        let contentView = MainSplitView(appState: appState, sharedPhysicsEngine: physicsEngine)
            .preferredColorScheme(UserDefaults.standard.bool(forKey: "darkModeEnabled") ? .dark : nil)
        window.show(contentView)
        debugLog("setupWindowContent: MainSplitView shown")
        window.physicsEngine = physicsEngine.engine
        debugLog("setupWindowContent: physicsEngine set")
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }

    // MARK: - Menu Actions

    @objc func addDose(_ sender: Any?) {
        NotificationCenter.default.post(name: .addDose, object: nil)
    }

    @objc func skipNext(_ sender: Any?) {
        NotificationCenter.default.post(name: .skipNext, object: nil)
    }

    @objc func takeNext(_ sender: Any?) {
        NotificationCenter.default.post(name: .takeNext, object: nil)
    }
}

@MainActor
private func setupMainMenu() {
    let mainMenu = NSMenu()

    // App menu
    let appMenuItem = NSMenuItem()
    let appMenu = NSMenu()
    appMenu.addItem(withTitle: "About Koffee", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
    appMenu.addItem(NSMenuItem.separator())
    appMenu.addItem(withTitle: "Quit Koffee", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    appMenuItem.submenu = appMenu
    mainMenu.addItem(appMenuItem)

    // Edit menu
    let editMenuItem = NSMenuItem()
    let editMenu = NSMenu(title: "Edit")
    editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
    editMenu.addItem(NSMenuItem.separator())
    editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    editMenuItem.submenu = editMenu
    mainMenu.addItem(editMenuItem)

    // Actions menu (new)
    let actionsMenuItem = NSMenuItem()
    let actionsMenu = NSMenu(title: "Actions")
    let addDoseItem = NSMenuItem(title: "Add Dose", action: #selector(AppDelegate.addDose(_:)), keyEquivalent: "n")
    addDoseItem.keyEquivalentModifierMask = .command
    actionsMenu.addItem(addDoseItem)
    let skipItem = NSMenuItem(title: "Skip Next", action: #selector(AppDelegate.skipNext(_:)), keyEquivalent: "s")
    skipItem.keyEquivalentModifierMask = .command
    actionsMenu.addItem(skipItem)
    let takeItem = NSMenuItem(title: "Take Next", action: #selector(AppDelegate.takeNext(_:)), keyEquivalent: "t")
    takeItem.keyEquivalentModifierMask = .command
    actionsMenu.addItem(takeItem)
    actionsMenuItem.submenu = actionsMenu
    mainMenu.addItem(actionsMenuItem)

    NSApplication.shared.mainMenu = mainMenu
}

// A render draws one surface and exits; nothing below runs for it (G4). It is placed before the
// application object is used, so a render never builds the menu bar, the window or the menu item.
if RenderHarness.isRendering {
    exit(RenderHarness.run())
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)

Task { @MainActor in
    setupMainMenu()
}
app.activate(ignoringOtherApps: true)
app.run()
