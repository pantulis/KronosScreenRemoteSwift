import AppKit

/// User-selectable frame scaling quality/algorithm for the LCD, with its compute backend.
enum FrameInterpolation: Int, CaseIterable, Identifiable {
    case nearest, low, medium, high     // CoreGraphics (CPU resampling)
    case lanczos, bicubic               // Core Image (GPU)
    case epx                            // pixel-art EPX 2× (CPU)

    var id: Int { rawValue }

    enum Backend {
        case coreGraphics(NSImageInterpolation)
        case coreImage(bicubic: Bool)
        case epx
    }

    var backend: Backend {
        switch self {
        case .nearest: return .coreGraphics(.none)
        case .low: return .coreGraphics(.low)
        case .medium: return .coreGraphics(.medium)
        case .high: return .coreGraphics(.high)
        case .lanczos: return .coreImage(bicubic: false)
        case .bicubic: return .coreImage(bicubic: true)
        case .epx: return .epx
        }
    }

    var label: String {
        switch self {
        case .nearest: return "Nearest — CPU"
        case .low: return "Low — CPU"
        case .medium: return "Medium — CPU"
        case .high: return "High (smooth) — CPU"
        case .lanczos: return "Lanczos — GPU"
        case .bicubic: return "Bicubic — GPU"
        case .epx: return "Pixel-art EPX 2× — CPU"
        }
    }
}
