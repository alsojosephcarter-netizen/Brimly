import SwiftUI
import AppKit
import EventKit

// Square Calendar and Reminders widgets that fly out to the left and right of the open notch.

enum WidgetSize {
    static let gap: CGFloat = 8
}

extension NotchModel {
    /// Free-floating squares: they start just below the menu bar and line up with the
    /// bottom of the notch. Only the notch touches the top of the screen. Hidden on the Mirror.
    var showsWidgets: Bool {
        if Prefs.shared.topBar { return false }
        return Prefs.shared.isOn(Feature.widgets) && expanded && page != .mirror && page != .browse && page != .player && page != .search && (Prefs.shared.leftWidget != .none || Prefs.shared.rightWidget != .none)
    }
    var widgetSide: CGFloat { min(expandedSize.height - barHeight - WidgetSize.gap, 152) }

    func refreshWidgets() {
        calendarStatus = EKEventStore.authorizationStatus(for: .event)
        remindersStatus = EKEventStore.authorizationStatus(for: .reminder)

        if calendarStatus == .fullAccess {
            let now = Date()
            let cal = Calendar.current
            let end = cal.date(byAdding: .day, value: 2, to: cal.startOfDay(for: now)) ?? now
            let pred = eventStore.predicateForEvents(withStart: now, end: end, calendars: nil)
            upcoming = eventStore.events(matching: pred)
                .filter { $0.endDate > now }
                .sorted { $0.startDate < $1.startDate }
                .prefix(3)
                .map { $0 }
        }

        if remindersStatus == .fullAccess {
            let pred = eventStore.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
            eventStore.fetchReminders(matching: pred) { [weak self] items in
                func due(_ r: EKReminder) -> Date { r.dueDateComponents?.date ?? .distantFuture }
                let sorted = (items ?? []).sorted {
                    due($0) != due($1) ? due($0) < due($1)
                                       : ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast)
                }
                DispatchQueue.main.async {
                    self?.openReminders = Array(sorted.prefix(4))
                    self?.reminderCount = items?.count ?? 0
                }
            }
        }
    }

    func askCalendar(_ type: EKEntityType) {
        let status = EKEventStore.authorizationStatus(for: type)
        if status == .notDetermined {
            let done: (Bool, Error?) -> Void = { _, _ in DispatchQueue.main.async { self.refreshWidgets() } }
            type == .event ? eventStore.requestFullAccessToEvents(completion: done)
                           : eventStore.requestFullAccessToReminders(completion: done)
        } else {
            openPrivacy(type == .event ? "Privacy_Calendars" : "Privacy_Reminders")
        }
    }

    func complete(_ r: EKReminder) {
        r.isCompleted = true
        try? eventStore.save(r, commit: true)
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            openReminders.removeAll { $0.calendarItemIdentifier == r.calendarItemIdentifier }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.refreshWidgets() }
    }
}

// MARK: - Fly-out

/// Starts tucked behind the notch, then slides out sideways.
struct SideFly<Content: View>: View {
    let fromLeft: Bool
    let distance: CGFloat
    let delay: Double
    @ViewBuilder let content: () -> Content
    @StateObject private var out = Flag()

    var body: some View {
        let calm = Prefs.shared.reduceMotion
        content()
            .offset(x: out.on || calm ? 0 : (fromLeft ? distance : -distance))
            .scaleEffect(out.on || calm ? 1 : 0.85, anchor: fromLeft ? .trailing : .leading)
            .opacity(out.on ? 1 : 0)
            .onAppear {
                withAnimation(calm ? .easeOut(duration: 0.2)
                                   : .spring(response: 0.45, dampingFraction: 0.7).delay(delay)) { out.on = true }
            }
    }
}

/// A plain rounded square, floating on its own. On close it shrinks into a blob and flies
/// into the notch (see MergeBlob).
struct WidgetShell<Content: View>: View {
    let side: CGFloat
    let closing: Bool
    let dx: CGFloat
    let dy: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        MergeBlob(closing: closing, size: CGSize(width: side, height: side), radius: 24,
                  end: Merge.widgetBlob, dx: dx, dy: dy) {
            content()
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 12)
                .frame(width: side, height: side, alignment: .topLeading)
                .foregroundStyle(.white)
        }
        .shadow(color: .black.opacity(closing ? 0 : 0.45), radius: 16, y: 6)
    }
}

// MARK: - Calendar

struct CalendarWidget: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(Date(), format: .dateTime.weekday(.abbreviated))
                    .font(.system(size: 11, weight: .bold)).textCase(.uppercase)
                    .foregroundStyle(.red)
                Text(Date(), format: .dateTime.day())
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                Spacer()
                Image(systemName: "calendar").font(.system(size: 11)).foregroundStyle(.white.opacity(0.4))
            }
            .contentShape(Rectangle())
            .onTapGesture { NSWorkspace.shared.open(URL(string: "ical://")!) }

            if model.calendarStatus != .fullAccess {
                AccessPrompt(text: "Show your events", action: { model.askCalendar(.event) })
            } else if model.upcoming.isEmpty {
                Spacer()
                Text("No more events today").font(.system(size: 11)).foregroundStyle(.white.opacity(0.45))
                    .frame(maxWidth: .infinity)
                Spacer()
            } else {
                ForEach(Array(model.upcoming.enumerated()), id: \.element.calendarItemIdentifier) { i, ev in
                    EventRow(event: ev).popIn(i, after: 0.25)
                }
                Spacer(minLength: 0)
            }
        }
    }
}

struct EventRow: View {
    let event: EKEvent

    var body: some View {
        HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 2)
                .fill(event.calendar.map { Color(nsColor: $0.color) } ?? .red)
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title ?? "Event").font(.system(size: 11, weight: .semibold)).lineLimit(1)
                Text(timeText).font(.system(size: 9)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
            }
            Spacer(minLength: 0)
            if let link = Monitors.meetingLink(event), event.startDate.timeIntervalSinceNow < 15 * 60 {
                Button { NSWorkspace.shared.open(link) } label: {
                    Image(systemName: "video.fill").font(.system(size: 8))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.green))
                }
                .buttonStyle(.plain)
            }
        }
        .frame(height: 26)
        .contentShape(Rectangle())
        .onTapGesture { NSWorkspace.shared.open(URL(string: "ical://")!) }
    }

    var timeText: String {
        if event.isAllDay { return Calendar.current.isDateInToday(event.startDate) ? "All day" : "Tomorrow · All day" }
        let t = event.startDate.formatted(date: .omitted, time: .shortened)
        if event.startDate <= Date() { return "Now · until " + event.endDate.formatted(date: .omitted, time: .shortened) }
        return Calendar.current.isDateInToday(event.startDate) ? t : "Tomorrow · " + t
    }
}

// MARK: - Reminders

struct RemindersWidget: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Reminders").font(.system(size: 12, weight: .bold)).foregroundStyle(.orange)
                Spacer()
                if model.remindersStatus == .fullAccess {
                    Text("\(model.reminderCount)")
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { NSWorkspace.shared.open(URL(string: "x-apple-reminderkit://")!) }

            if model.remindersStatus != .fullAccess {
                AccessPrompt(text: "Show your reminders", action: { model.askCalendar(.reminder) })
            } else if model.openReminders.isEmpty {
                Spacer()
                Label("All done", systemImage: "checkmark.circle").font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.45))
                    .frame(maxWidth: .infinity)
                Spacer()
            } else {
                ForEach(Array(model.openReminders.enumerated()), id: \.element.calendarItemIdentifier) { i, r in
                    ReminderRow(reminder: r, model: model).popIn(i, after: 0.3)
                }
                Spacer(minLength: 0)
            }
        }
    }
}

struct ReminderRow: View {
    let reminder: EKReminder
    @ObservedObject var model: NotchModel
    @StateObject private var hover = Flag()
    @StateObject private var ticked = Flag()

    var body: some View {
        HStack(spacing: 7) {
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { ticked.on = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { model.complete(reminder) }
            } label: {
                Image(systemName: ticked.on ? "checkmark.circle.fill" : hover.on ? "checkmark.circle" : "circle")
                    .font(.system(size: 13))
                    .foregroundStyle(reminder.calendar.map { Color(nsColor: $0.color) } ?? .orange)
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.bounce, value: ticked.on)
            }
            .buttonStyle(.plain)
            .onHover { hover.on = $0 }
            VStack(alignment: .leading, spacing: 0) {
                Text(reminder.title ?? "Reminder").font(.system(size: 11)).lineLimit(1)
                    .strikethrough(ticked.on)
                    .opacity(ticked.on ? 0.5 : 1)
                if let due = reminder.dueDateComponents?.date {
                    Text(dueText(due)).font(.system(size: 9))
                        .foregroundStyle(due < Date() ? .red : .white.opacity(0.45))
                }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 20)
        .transition(.opacity.combined(with: .move(edge: .leading)))
    }

    func dueText(_ d: Date) -> String {
        let cal = Calendar.current
        let hasTime = reminder.dueDateComponents?.hour != nil
        let time = hasTime ? " " + d.formatted(date: .omitted, time: .shortened) : ""
        if cal.isDateInToday(d) { return "Today" + time }
        if cal.isDateInTomorrow(d) { return "Tomorrow" + time }
        if cal.isDateInYesterday(d) { return "Yesterday" + time }
        return d.formatted(.dateTime.day().month()) + time
    }
}

struct AccessPrompt: View {
    let text: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            Spacer()
            Button(action: action) {
                Text("Allow access").font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(Color.white.opacity(0.14)))
            }
            .buttonStyle(.plain)
            Text(text).font(.system(size: 10)).foregroundStyle(.white.opacity(0.45))
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Choosing what goes in each widget

struct WidgetBody: View {
    let kind: WidgetKind
    @ObservedObject var model: NotchModel

    var body: some View {
        switch kind {
        case .calendar: CalendarWidget(model: model)
        case .reminders: RemindersWidget(model: model)
        case .weather: WeatherWidget()
        case .battery: BatteryWidget(model: model)
        case .system: SystemWidget(model: model)
        case .none: EmptyView()
        }
    }
}

struct BatteryWidget: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        let power = model.charging || model.onPower
        let color: Color = power ? .green : (model.battery <= 20 ? .red : .white)
        VStack(spacing: 6) {
            HStack {
                Text("Battery").font(.system(size: 11, weight: .bold)).foregroundStyle(.green)
                Spacer()
                if power { Image(systemName: "bolt.fill").font(.system(size: 10)).foregroundStyle(.green) }
            }
            Spacer(minLength: 0)
            ZStack {
                Circle().stroke(Color.white.opacity(0.1), lineWidth: 7)
                Circle().trim(from: 0, to: CGFloat(model.battery) / 100)
                    .stroke(color, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(model.battery)%").font(.system(size: 16, weight: .bold, design: .rounded)).monospacedDigit()
            }
            .frame(width: 64, height: 64)
            Spacer(minLength: 0)
            Text(detail).font(.system(size: 10)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
        }
    }

    var detail: String {
        if let m = model.minutesLeft {
            let t = String(format: "%d:%02d", m / 60, m % 60)
            return model.charging ? "Full in \(t)" : "\(t) left"
        }
        return model.charging ? "Charging" : (model.onPower ? "On power" : "On battery")
    }
}

struct SystemWidget: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("System").font(.system(size: 11, weight: .bold)).foregroundStyle(.green)
            bar("CPU", model.cpu / 100, .blue)
            bar("GPU", (model.gpu ?? 0) / 100, .purple)
            bar("RAM", model.ramUsed / model.ramTotal, .yellow)
            bar("Disk", model.diskUsed / model.diskTotal, .cyan)
            Spacer(minLength: 0)
        }
    }

    func bar(_ label: String, _ v: Double, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label).font(.system(size: 9, weight: .semibold))
                Spacer()
                Text("\(Int((v.isFinite ? v : 0) * 100))%").font(.system(size: 9)).monospacedDigit()
                    .foregroundStyle(.white.opacity(0.6))
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.1))
                    Capsule().fill(c).frame(width: g.size.width * max(0, min(1, v.isFinite ? v : 0)))
                }
            }
            .frame(height: 4)
        }
    }
}
