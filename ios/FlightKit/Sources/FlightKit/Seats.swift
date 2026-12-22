import Foundation

/// Seat letters by aircraft type: groups of letters between aisles, left to
/// right facing forward. Airlines vary, so the app lets you flip the side.
public enum SeatMaps {
    public static let layouts: [(name: String, groups: [String])] = [
        ("Airbus A220", ["AC", "DEF"]),
        ("Airbus A319/A320/A321", ["ABC", "DEF"]),
        ("Boeing 737", ["ABC", "DEF"]),
        ("Boeing 757", ["ABC", "DEF"]),
        ("Embraer E170–E195", ["AC", "DF"]),
        ("Dash 8 / ATR", ["AC", "DF"]),
        ("Airbus A330", ["AC", "DEFG", "HK"]),
        ("Airbus A350", ["ABC", "DEF", "GHK"]),
        ("Airbus A380 (main deck)", ["ABC", "DEFG", "HJK"]),
        ("Boeing 767", ["AB", "CDE", "FG"]),
        ("Boeing 777", ["ABC", "DEFG", "HJK"]),
        ("Boeing 787", ["ABC", "DEF", "GHJ"]),
    ]

    public static func groups(for aircraft: String?) -> [String]? {
        guard let a = aircraft, !a.isEmpty else { return nil }
        return layouts.first { $0.name == a }?.groups
    }
}

public enum SeatPosition: String, Codable, Sendable {
    case window, middle, aisle
}

public struct SeatInfo: Equatable, Sendable {
    public var row: Int?
    public var letter: Character
    public var side: Side?           // nil = centre section, no window
    public var position: SeatPosition
    public var groups: [String]

    public var isWindow: Bool { position == .window }

    public var description: String {
        switch (position, side) {
        case (.window, let s?): return "window · \(s.rawValue) side"
        case (let p, let s?): return "\(p.rawValue) · \(s.rawValue) side"
        default: return "centre section"
        }
    }

    /// "23A" with an optional aircraft type. Without a type, A–C is the left
    /// side and D onwards the right, as on most narrow-bodies; letters after F
    /// mean a wide-body with 3-4-3 seating.
    public static func parse(_ seat: String, aircraft: String? = nil) -> SeatInfo? {
        let s = seat.trimmingCharacters(in: .whitespaces).uppercased()
        guard let letter = s.last, letter.isLetter else { return nil }
        let row = Int(s.dropLast())
        let groups = SeatMaps.groups(for: aircraft) ?? (letter > "F" ? ["ABC", "DEFG", "HJK"] : ["ABC", "DEF"])
        guard let gi = groups.firstIndex(where: { $0.contains(letter) }) else { return nil }
        let g = Array(groups[gi])
        let pos = g.firstIndex(of: letter)!
        let side: Side? = gi == 0 ? .left : gi == groups.count - 1 ? .right : nil
        let position: SeatPosition
        if gi == 0 && pos == 0 || gi == groups.count - 1 && pos == g.count - 1 {
            position = .window
        } else if (gi > 0 && pos == 0) || (gi < groups.count - 1 && pos == g.count - 1) {
            position = .aisle
        } else {
            position = .middle
        }
        return SeatInfo(row: row, letter: letter, side: side, position: position, groups: groups)
    }
}
