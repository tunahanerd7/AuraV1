import SwiftUI
import Combine
import EventKit
import EventKitUI

// MARK: - TAKVİME EKLE
// iOS 17+: Apple'ın takvim düzenleyicisi uygulama dışında çalışır, takvim izni istemez.
struct NoctCalendarItem: Identifiable {
    let id = UUID()
    let title: String
    let start: Date
    let end: Date
    let location: String
    let notes: String
    let url: URL?
}

struct NoctCalendarSheet: UIViewControllerRepresentable {
    let item: NoctCalendarItem
    @Environment(\.dismiss) private var dismiss
    private static let store = EKEventStore()

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let e = EKEvent(eventStore: Self.store)
        e.title = item.title
        e.startDate = item.start
        e.endDate = item.end
        e.location = item.location.isEmpty ? nil : item.location
        e.notes = item.notes.isEmpty ? nil : item.notes
        e.url = item.url
        e.addAlarm(EKAlarm(relativeOffset: -2 * 60 * 60))
        let vc = EKEventEditViewController()
        vc.eventStore = Self.store
        vc.event = e
        vc.editViewDelegate = context.coordinator
        return vc
    }
    func updateUIViewController(_ vc: EKEventEditViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(dismiss: { dismiss() }) }

    final class Coordinator: NSObject, EKEventEditViewDelegate {
        let dismiss: () -> Void
        init(dismiss: @escaping () -> Void) { self.dismiss = dismiss }
        func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) {
            if action == .saved { HapticManager.shared.lightImpact() }
            dismiss()
        }
    }
}
