import Foundation
import UserNotifications

/// Holds all doses and pens, saves them as JSON on the phone, and applies the dose logic.
final class DoseStore: ObservableObject {
    @Published var data = AppData()
    @Published var gapAlert: Dose?
    @Published var repeatAlert: String?

    private let url: URL

    init() {
        url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("penlog.json")
        if let d = try? Data(contentsOf: url),
           let a = try? JSONDecoder().decode(AppData.self, from: d) {
            data = a
        }
    }

    func save() {
        if let d = try? JSONEncoder().encode(data) {
            try? d.write(to: url, options: .atomic)
        }
    }

    // MARK: - Doses

    func add(_ d: Dose) {
        data.doses.append(d)
        data.doses.sort { $0.ts > $1.ts }
        save()
    }

    func update(_ d: Dose) {
        guard let i = data.doses.firstIndex(where: { $0.id == d.id }) else { return }
        data.doses[i] = d
        data.doses.sort { $0.ts > $1.ts }
        save()
    }

    func delete(_ id: UUID) {
        data.doses.removeAll { $0.id == id }
        save()
    }

    // MARK: - Pens

    func penName(_ id: String?) -> String {
        guard let id = id else { return "" }
        return data.pens[id]?.name ?? "Pen"
    }

    func ensurePen(_ id: String) {
        if data.pens[id] == nil {
            data.pens[id] = PenInfo(name: "Pen \(data.pens.count + 1)")
            save()
        }
    }

    func removePen(_ id: String) {
        data.pens[id] = nil
        save()
    }

    // MARK: - Protocol events

    /// Called at the start of every move. Detects plunger travel that happened while disconnected.
    func checkGap(pen: String, start: Int) {
        ensurePen(pen)
        guard let last = data.pens[pen]?.lastPos else { return }
        let diff = start - last
        let spu = data.stepsPerUnit
        if Double(diff) > spu * 0.5 {
            let g = Dose(ts: data.pens[pen]?.lastSeen ?? Date(), penID: pen,
                         units: Double(diff) / spu, steps: diff, source: .gap,
                         start: last, end: start,
                         note: "Delivered while disconnected — time unknown")
            add(g)
            gapAlert = g
            notify("Missed dose found",
                   "\(fmtU(g.units))u was delivered on \(penName(pen)) while disconnected. Open PenLog to set the time.")
        }
        data.pens[pen]?.lastPos = start
        save()
    }

    /// Called when a move finishes ("write complete") or times out.
    func logLive(pen: String, start: Int, target: Int, ts: Date, timedOut: Bool) {
        let steps = target - start
        guard steps > 0 else { return }
        ensurePen(pen)
        data.pens[pen]?.lastPos = target
        data.pens[pen]?.lastSeen = Date()
        let units = Double(steps) / data.stepsPerUnit
        add(Dose(ts: ts, penID: pen, units: units, steps: steps, source: .live,
                 start: start, end: target,
                 note: timedOut ? "No completion message received" : ""))
        notify("Dose logged", "\(fmtU(units))u on \(penName(pen))")
        checkRepeat(pen)
    }

    /// Flags three identical doses at regular short intervals (possible auto-repeat fault).
    func checkRepeat(_ pen: String) {
        guard data.flagRepeats else { return }
        let live = Array(data.doses.filter { $0.penID == pen && $0.source == .live }.prefix(3))
        guard live.count == 3 else { return }
        let same = live.allSatisfy { abs($0.steps - live[0].steps) <= 2 }
        let g1 = live[0].ts.timeIntervalSince(live[1].ts)
        let g2 = live[1].ts.timeIntervalSince(live[2].ts)
        guard same, g1 < 40, g2 < 40, abs(g1 - g2) < 3 else { return }
        for d in live {
            if let i = data.doses.firstIndex(where: { $0.id == d.id }) { data.doses[i].flag = true }
        }
        save()
        let msg = "\(penName(pen)) logged 3 identical \(fmtU(live[0].units))u doses about \(Int(g1)) s apart. "
            + "If you didn't press the button each time, the pen may be auto-repeating doses. "
            + "Remove the cartridge and needle and don't inject with it."
        repeatAlert = msg
        notify("Possible pen fault", msg)
    }

    func notify(_ title: String, _ body: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }

    // MARK: - Export

    func csvURL() -> URL {
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"
        let tf = DateFormatter(); tf.dateFormat = "HH:mm:ss"
        var out = "date,time,units,pen,source,start_pos,end_pos,note\n"
        for d in data.doses.reversed() {
            let startS: String = d.start.map { String($0) } ?? ""
            let endS: String = d.end.map { String($0) } ?? ""
            let fields: [String] = [df.string(from: d.ts), tf.string(from: d.ts), fmtU(d.units),
                                    penName(d.penID), d.source.rawValue, startS, endS, d.note]
            let quoted: [String] = fields.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
            out += quoted.joined(separator: ",") + "\n"
        }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("penlog-doses.csv")
        try? out.write(to: u, atomically: true, encoding: .utf8)
        return u
    }
}
