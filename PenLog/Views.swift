import SwiftUI
import Charts
import CoreBluetooth

// MARK: - Root

struct ContentView: View {
    @EnvironmentObject var store: DoseStore

    var body: some View {
        TabView {
            OverviewView().tabItem { Label("Overview", systemImage: "chart.bar") }
            HistoryView().tabItem { Label("History", systemImage: "list.bullet") }
            SettingsView().tabItem { Label("Pens", systemImage: "gearshape") }
        }
        .alert("Missed dose found", isPresented: Binding(get: { store.gapAlert != nil },
                                                       set: { if !$0 { store.gapAlert = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("\(fmtU(store.gapAlert?.units ?? 0))u was delivered while the pen wasn't connected. Tap it in History to set the real time.")
        }
        .alert("Possible pen fault", isPresented: Binding(get: { store.repeatAlert != nil },
                                                        set: { if !$0 { store.repeatAlert = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.repeatAlert ?? "")
        }
    }
}

// MARK: - Shared rows

struct DoseRow: View {
    @EnvironmentObject var store: DoseStore
    let dose: Dose

    var body: some View {
        HStack(spacing: 12) {
            Text((dose.source == .gap ? "~" : "") + dose.ts.formatted(date: .omitted, time: .shortened))
                .foregroundStyle(.secondary)
                .frame(width: 78, alignment: .leading)
                .monospacedDigit()
            Text(fmtU(dose.units) + "u")
                .font(.headline)
                .frame(width: 64, alignment: .leading)
                .monospacedDigit()
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if dose.source == .gap { Tag(text: "offline", color: .orange) }
                    if dose.source == .manual { Tag(text: "manual", color: .blue) }
                    if dose.flag { Tag(text: "repeat?", color: .red) }
                    Text(store.penName(dose.penID)).font(.caption).foregroundStyle(.secondary)
                }
                if !dose.note.isEmpty {
                    Text(dose.note).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
        }
        .contentShape(Rectangle())
    }
}

struct Tag: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text)
            .font(.caption2)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(color.opacity(0.25))
            .foregroundStyle(color)
            .clipShape(RoundedRectangle(cornerRadius: 5))
    }
}

struct StatTile: View {
    let value: String
    let label: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title2.bold()).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - Overview

struct DayTotal: Identifiable {
    let day: Date
    let units: Double
    var id: Date { day }
}

struct HourCount: Identifiable {
    let hour: Int
    let count: Int
    var id: Int { hour }
}

struct OverviewView: View {
    @EnvironmentObject var store: DoseStore
    @EnvironmentObject var ble: BLEManager
    @State private var editing: Dose?
    @State private var adding = false

    private var doses: [Dose] { store.data.doses }
    private var lastDose: Dose? { doses.first { $0.source != .gap } }

    private var todayUnits: Double {
        doses.filter { Calendar.current.isDateInToday($0.ts) }.reduce(0) { $0 + $1.units }
    }
    private var weekUnits: Double {
        let cutoff = Date().addingTimeInterval(-7 * 86400)
        return doses.filter { $0.ts > cutoff }.reduce(0) { $0 + $1.units }
    }
    private var last30: [Dose] {
        let cutoff = Date().addingTimeInterval(-30 * 86400)
        return doses.filter { $0.ts > cutoff && $0.source != .gap }
    }
    private var avgDose: String {
        let l = last30
        guard !l.isEmpty else { return "–" }
        return fmtU(l.reduce(0) { $0 + $1.units } / Double(l.count)) + "u"
    }
    private var daily: [DayTotal] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        return (0..<14).reversed().map { i -> DayTotal in
            let day = cal.date(byAdding: .day, value: -i, to: today)!
            let total = doses.filter { cal.isDate($0.ts, inSameDayAs: day) }.reduce(0) { $0 + $1.units }
            return DayTotal(day: day, units: total)
        }
    }
    private var hourly: [HourCount] {
        var counts = Array(repeating: 0, count: 24)
        for d in last30 { counts[Calendar.current.component(.hour, from: d.ts)] += 1 }
        return (0..<24).map { HourCount(hour: $0, count: counts[$0]) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Circle()
                            .fill(ble.connected.isEmpty ? Color.orange : Color.green)
                            .frame(width: 10, height: 10)
                        Text(ble.state)
                    }
                }
                Section("Summary") {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        StatTile(value: lastDose.map { fmtU($0.units) + "u" } ?? "–",
                                 label: lastDose.map { "Last · " + $0.ts.formatted(.relative(presentation: .named)) } ?? "Last dose")
                        StatTile(value: fmtU(todayUnits), label: "Units today")
                        StatTile(value: fmtU(weekUnits), label: "Units last 7 days")
                        StatTile(value: avgDose, label: "Avg dose (30 days)")
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                }
                Section("Units per day (14 days)") {
                    Chart(daily) { d in
                        BarMark(x: .value("Day", d.day, unit: .day), y: .value("Units", d.units))
                    }
                    .frame(height: 160)
                }
                Section("Time of day (30 days)") {
                    Chart(hourly) { h in
                        BarMark(x: .value("Hour", h.hour), y: .value("Doses", h.count))
                    }
                    .chartXScale(domain: 0...23)
                    .chartXAxis {
                        AxisMarks(values: [0, 6, 12, 18]) { v in
                            AxisValueLabel {
                                if let h = v.as(Int.self) {
                                    Text(h == 0 ? "12a" : h < 12 ? "\(h)a" : h == 12 ? "12p" : "\(h - 12)p")
                                }
                            }
                        }
                    }
                    .frame(height: 140)
                }
                Section("Recent") {
                    if doses.isEmpty {
                        Text("No doses yet. Add your pen in the Pens tab, then dose.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(doses.prefix(8))) { d in
                        DoseRow(dose: d).onTapGesture { editing = d }
                    }
                }
            }
            .navigationTitle("PenLog")
            .toolbar {
                Button { adding = true } label: { Image(systemName: "plus") }
            }
            .sheet(item: $editing) { d in DoseEditView(dose: d) }
            .sheet(isPresented: $adding) { DoseEditView(dose: nil) }
        }
    }
}

// MARK: - History

struct DayGroup: Identifiable {
    let day: Date
    let items: [Dose]
    var id: Date { day }
}

struct HistoryView: View {
    @EnvironmentObject var store: DoseStore
    @State private var editing: Dose?

    private var groups: [DayGroup] {
        let g = Dictionary(grouping: store.data.doses) { Calendar.current.startOfDay(for: $0.ts) }
        return g.keys.sorted(by: >).map { day in
            DayGroup(day: day, items: (g[day] ?? []).sorted { $0.ts > $1.ts })
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if store.data.doses.isEmpty {
                    Text("No doses yet.").foregroundStyle(.secondary)
                }
                ForEach(groups) { group in
                    Section(group.day.formatted(date: .abbreviated, time: .omitted)) {
                        ForEach(group.items) { d in
                            DoseRow(dose: d).onTapGesture { editing = d }
                        }
                        .onDelete { idx in
                            for i in idx { store.delete(group.items[i].id) }
                        }
                    }
                }
            }
            .navigationTitle("History")
            .toolbar {
                ShareLink(item: store.csvURL()) {
                    Label("Export CSV", systemImage: "square.and.arrow.up")
                }
            }
            .sheet(item: $editing) { d in DoseEditView(dose: d) }
        }
    }
}

// MARK: - Add / edit

struct DoseEditView: View {
    @EnvironmentObject var store: DoseStore
    @Environment(\.dismiss) private var dismiss
    let dose: Dose?

    @State private var ts = Date()
    @State private var units = ""
    @State private var note = ""

    private var parsedUnits: Double? { Double(units.replacingOccurrences(of: ",", with: ".")) }

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Time", selection: $ts)
                TextField("Units", text: $units).keyboardType(.decimalPad)
                TextField("Note (optional)", text: $note)
                if let d = dose {
                    if d.source == .gap {
                        Text("This dose was delivered while the pen wasn't connected. Set the time you actually dosed.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Section {
                        Button("Delete dose", role: .destructive) {
                            store.delete(d.id)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(dose == nil ? "Add dose" : "Edit dose")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(parsedUnits == nil)
                }
            }
            .onAppear {
                if let d = dose {
                    ts = d.ts
                    units = fmtU(d.units)
                    note = d.note
                }
            }
        }
    }

    private func save() {
        let u = parsedUnits ?? 0
        if var d = dose {
            d.ts = ts
            d.units = u
            d.note = note
            store.update(d)
        } else {
            store.add(Dose(ts: ts, penID: nil, units: u, steps: Int(u * store.data.stepsPerUnit),
                           source: .manual, start: nil, end: nil, note: note))
        }
        dismiss()
    }
}

// MARK: - Pens & settings

struct SettingsView: View {
    @EnvironmentObject var store: DoseStore
    @EnvironmentObject var ble: BLEManager
    @State private var showScan = false

    private var penIDs: [String] { store.data.pens.keys.sorted() }

    private func posText(_ id: String) -> String {
        if let p = store.data.pens[id]?.lastPos { return "pos \(p)" }
        return "pos –"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(penIDs, id: \.self) { id in
                        HStack {
                            Circle()
                                .fill(ble.connected.contains(UUID(uuidString: id) ?? UUID()) ? Color.green : Color.gray)
                                .frame(width: 8, height: 8)
                            TextField("Name", text: Binding(
                                get: { store.data.pens[id]?.name ?? "" },
                                set: { store.data.pens[id]?.name = $0; store.save() }))
                            Spacer()
                            Text(posText(id))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .swipeActions {
                            Button("Forget", role: .destructive) { ble.forget(id) }
                        }
                    }
                    Button {
                        showScan = true
                        ble.startScan()
                    } label: {
                        Label("Add a pen", systemImage: "plus.circle")
                    }
                } header: {
                    Text("Pens")
                } footer: {
                    Text("Once a pen is added, PenLog reconnects by itself whenever you wake the pen, even with the app in the background. Don't swipe PenLog away in the app switcher, or iOS stops waking it until you open it again.")
                }

                Section {
                    HStack {
                        Text("Motor steps per unit")
                        Spacer()
                        TextField("83.1", value: $store.data.stepsPerUnit, format: .number)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                    }
                    Toggle("Warn about repeating doses", isOn: $store.data.flagRepeats)
                } header: {
                    Text("Settings")
                } footer: {
                    Text("Measured on the AEI-03: 10u = 831 steps, 20u = 1663 steps.")
                }
                .onChange(of: store.data.stepsPerUnit) { _ in store.save() }
                .onChange(of: store.data.flagRepeats) { _ in store.save() }

                Section("Bluetooth log") {
                    NavigationLink("Show raw log") { RawLogView() }
                }
            }
            .navigationTitle("Pens")
            .sheet(isPresented: $showScan, onDismiss: { ble.stopScan() }) { ScanView() }
        }
    }
}

struct ScanView: View {
    @EnvironmentObject var ble: BLEManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if ble.discovered.isEmpty {
                        HStack {
                            if ble.scanning { ProgressView() }
                            Text(ble.scanning ? "Searching… wake the pen now" : "No pen found. Wake the pen and try again.")
                                .foregroundStyle(.secondary)
                        }
                    }
                    ForEach(ble.discovered, id: \.identifier) { p in
                        Button {
                            ble.addPen(p)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading) {
                                Text(p.name ?? "Unknown pen")
                                Text(p.identifier.uuidString).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                } footer: {
                    Text("Only pens named QTLT-… are shown.")
                }
            }
            .navigationTitle("Add a pen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Rescan") { ble.startScan() }.disabled(ble.scanning)
                }
            }
        }
    }
}

struct RawLogView: View {
    @EnvironmentObject var ble: BLEManager
    var body: some View {
        List {
            ForEach(Array(ble.rawLog.enumerated().reversed()), id: \.offset) { item in
                Text(item.element).font(.system(.caption2, design: .monospaced))
            }
        }
        .navigationTitle("Raw log")
    }
}
