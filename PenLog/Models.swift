import Foundation

enum DoseSource: String, Codable {
    case live, gap, manual
}

struct Dose: Identifiable, Codable, Equatable {
    var id = UUID()
    var ts: Date
    var penID: String?
    var units: Double
    var steps: Int
    var source: DoseSource
    var start: Int?
    var end: Int?
    var note: String = ""
    var flag: Bool = false
}

struct PenInfo: Codable, Equatable {
    var name: String
    var lastPos: Int?
    var lastSeen: Date?
}

struct AppData: Codable {
    var doses: [Dose] = []
    var pens: [String: PenInfo] = [:]
    var stepsPerUnit: Double = 83.1
    var flagRepeats: Bool = true
}

/// Formats units to one decimal, dropping a trailing ".0".
func fmtU(_ u: Double) -> String {
    let r = (u * 10).rounded() / 10
    if r == r.rounded() { return String(format: "%.0f", r) }
    return String(format: "%.1f", r)
}
