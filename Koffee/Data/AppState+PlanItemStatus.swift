import Foundation
import Combine
import GRDB

@MainActor
extension AppState {
    // MARK: - Plan Item Status
    func updatePlanItemStatus(id: String, status: PlanItemStatus) throws {
        try planRepo.updateStatus(id: id, status: status)

        guard let item = planRepo.items.first(where: { $0.id == id }), item.compoundUuid == "caffeine" else { return }
        // Found by its id, never among today's doses: an item taken before midnight and tapped again
        // after it was logged twice (refused by the database) or left its dose behind when skipped.
        let logged = doseRepo.doses.first { $0.id == id }

        if status == .taken, logged == nil {
            try doseRepo.addWithId(id: id, timestamp: DateHelper.now, caffeineMg: item.doseMg, beverageName: "Coffee")
        }

        if status == .skipped {
            if let logged { try doseRepo.delete(logged) }
            // NOTE: skipping RETAINS the plan item with status .skipped. The UI
            // (ProtocolTimelineView / skippedPlanItemIds) reads skipped state from
            // persisted rows, so deleting the row here made "skipped" unrepresentable.
            // Row deletion is refreshDailyPlan's job, not a status transition.
        }
    }

    func skipPlanItem(id: String) throws {
        try updatePlanItemStatus(id: id, status: .skipped)
    }
}
