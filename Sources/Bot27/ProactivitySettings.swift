import Foundation

/// Per-bot preferences survive disconnecting a source or changing providers.
struct ProactivitySettings: Codable, Equatable {
    var level: Level = .balanced
    var frequency: Frequency = .auto
    var automaticCheckIns: Bool?
    var automaticTasks: Bool?
    var tracksTasks: Bool {
        get { automaticTasks ?? true }
        set { automaticTasks = newValue }
    }

    enum Frequency: Int, Codable, CaseIterable {
        case auto = 0, minute = 1, three = 3, five = 5, fifteen = 15, thirty = 30
        case hourly = 60, twoHours = 120, fourHours = 240

        var needsProbe: Bool { self != .auto && rawValue < 60 }

        var label: String {
            switch self {
            case .auto: return "Automatic"
            case .minute: return "Every minute"
            case .hourly: return "Every hour"
            case .twoHours, .fourHours: return "Every \(rawValue / 60) hours"
            default: return "Every \(rawValue) minutes"
            }
        }
    }

    enum Level: String, Codable, CaseIterable {
        case low, balanced, high

        var calendarLeadMinutes: Int {
            switch self {
            case .low: return 10
            case .balanced: return 30
            case .high: return 60
            }
        }

        var description: String {
            switch self {
            case .low: return "Only urgent updates and replies you’re waiting for."
            case .balanced: return "Important updates, deadlines and replies you’re waiting for."
            case .high: return "Also flag useful updates that don’t need a response."
            }
        }

        func allows(_ priority: String?) -> Bool {
            switch priority {
            case "urgent": return true
            case "important", nil: return self != .low
            case "update": return self == .high
            default: return false
            }
        }
    }

    func frequencies(canProbe: Bool) -> [Frequency] {
        Frequency.allCases.filter { !$0.needsProbe || $0 == frequency || canProbe }
    }
}
