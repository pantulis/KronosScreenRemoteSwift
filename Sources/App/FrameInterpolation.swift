import AppKit

/// User-selectable frame scaling quality for the LCD.
enum FrameInterpolation: Int, CaseIterable, Identifiable {
    case none, low, medium, high
    var id: Int { rawValue }

    var ns: NSImageInterpolation {
        switch self {
        case .none: return .none
        case .low: return .low
        case .medium: return .medium
        case .high: return .high
        }
    }

    var label: String {
        switch self {
        case .none: return "Sharp (nearest)"
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "Smooth (high)"
        }
    }
}
