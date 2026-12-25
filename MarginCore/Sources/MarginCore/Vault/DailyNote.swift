import Foundation

public enum DailyNote {
    public enum Format: String, Sendable, Codable, CaseIterable {
        case dashed = "yyyy-MM-dd"
        case compact = "yyyyMMdd"
        case nested = "yyyy/MM/dd"
    }

    public static func path(for date: Date, in folder: VaultPath, format: Format, timeZone: TimeZone = .current) -> VaultPath? {
        let day = LocalTime(date, timeZone: timeZone)
        let relative = switch format {
        case .dashed: day.date
        case .compact: day.date.replacingOccurrences(of: "-", with: "")
        case .nested: day.date.replacingOccurrences(of: "-", with: "/")
        }
        return VaultPath((folder.isRoot ? "" : folder.string + "/") + relative + ".md")
    }
}

/// A date in the Gregorian calendar with ASCII digits, whatever the user's calendar and region are.
struct LocalTime {
    let date: String
    let time: String

    init(_ moment: Date, timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: moment)
        date = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
        time = String(format: "%02d:%02d", parts.hour!, parts.minute!)
    }
}

public enum NoteTemplate {
    /// Replaces {{title}}, {{date}} and {{time}} in one pass, so a title that looks like a token isn't expanded again.
    public static func expand(_ template: String, title: String, date: Date, timeZone: TimeZone = .current) -> String {
        let now = LocalTime(date, timeZone: timeZone)
        var result = ""
        var rest = template[...]
        while let open = rest.range(of: "{{", options: .literal) {
            result += rest[..<open.lowerBound]
            rest = rest[open.lowerBound...]
            let tokens = [("{{title}}", title), ("{{date}}", now.date), ("{{time}}", now.time)]
            if let (token, value) = tokens.first(where: { rest.hasPrefix($0.0) }) {
                result += value
                rest = rest.dropFirst(token.count)
            } else {
                result += rest.prefix(1)
                rest = rest.dropFirst()
            }
        }
        return result + rest
    }
}
