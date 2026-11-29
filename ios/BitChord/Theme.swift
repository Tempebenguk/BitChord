import SwiftUI
import UIKit

enum Metrics {
    static let gutter: CGFloat = 16
    static let cardWidth: CGFloat = 150
    static let videoCardWidth: CGFloat = 248
    static let rowsPerColumn = 4
}

extension Font {
    static let bcDisplay = Font.largeTitle.weight(.heavy)
    static let bcHeadline = Font.title2.weight(.bold)
    static let bcTitleLarge = Font.title3.weight(.bold)
    static let bcTitle = Font.callout.weight(.semibold)
    static let bcBody = Font.subheadline
    static let bcLabel = Font.caption.weight(.semibold)
}

extension View {
    func thumbnailBorder(_ radius: CGFloat?) -> some View {
        overlay {
            if let radius {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.15), lineWidth: 1)
            }
        }
    }
}

struct PagePalette: Equatable {
    let background: Color
    let elevated: Color
    let accent: Color
    let secondary: Color

    static func make(tint: UIColor?, dark: Bool) -> PagePalette {
        let secondary = Color.primary.opacity(0.68)
        guard let tint else {
            return PagePalette(
                background: Color(uiColor: .systemBackground),
                elevated: Color(uiColor: .secondarySystemBackground),
                accent: .brand,
                secondary: secondary
            )
        }
        let base = RGB(tint)
        let background = dark ? base.mixed(with: .black, by: 0.82) : base.mixed(with: .white, by: 0.88)
        let elevated = dark ? background.mixed(with: .white, by: 0.08) : background.mixed(with: .black, by: 0.06)
        var accent = base
        for _ in 0..<10 where accent.contrast(with: background) < 4.5 {
            accent = accent.mixed(with: dark ? .white : .black, by: 0.15)
        }
        return PagePalette(
            background: background.color,
            elevated: elevated.color,
            accent: accent.color,
            secondary: secondary
        )
    }
}

private struct RGB: Equatable {
    let red: Double, green: Double, blue: Double

    static let black = RGB(red: 0, green: 0, blue: 0)
    static let white = RGB(red: 1, green: 1, blue: 1)

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    init(_ color: UIColor) {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        self.init(red: red, green: green, blue: blue)
    }

    var color: Color { Color(red: red, green: green, blue: blue) }

    func mixed(with other: RGB, by amount: Double) -> RGB {
        RGB(
            red: red + (other.red - red) * amount,
            green: green + (other.green - green) * amount,
            blue: blue + (other.blue - blue) * amount
        )
    }

    var luminance: Double {
        func linear(_ channel: Double) -> Double {
            channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    func contrast(with other: RGB) -> Double {
        let (light, dark) = luminance > other.luminance ? (luminance, other.luminance) : (other.luminance, luminance)
        return (light + 0.05) / (dark + 0.05)
    }
}

enum CoverTint {
    private static let cache = NSCache<NSURL, UIColor>()

    static func color(for url: URL?) async -> UIColor? {
        guard let url else { return nil }
        if let cached = cache.object(forKey: url as NSURL) { return cached }
        guard
            let response = try? await URLSession.shared.data(from: url),
            let color = UIImage(data: response.0)?.averageColor
        else { return nil }
        cache.setObject(color, forKey: url as NSURL)
        return color
    }
}
