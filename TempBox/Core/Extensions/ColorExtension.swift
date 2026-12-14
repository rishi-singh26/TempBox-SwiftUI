//
//  ColorExtension.swift
//  TempBox
//
//  Created by Rishi Singh on 12/06/25.
//

import SwiftUI

extension Color {
    /// Initialize a Color using a hex code
    init(hex: String) {
        var hexSanitized = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        hexSanitized = hexSanitized.replacingOccurrences(of: "#", with: "")

        var int: UInt64 = 0
        Scanner(string: hexSanitized).scanHexInt64(&int)

        let r, g, b, a: Double
         switch hexSanitized.count {
         case 6: // RGB (e.g., "#RRGGBB")
             r = Double((int >> 16) & 0xFF) / 255.0
             g = Double((int >> 8) & 0xFF) / 255.0
             b = Double(int & 0xFF) / 255.0
             a = 1.0
         case 8: // RGBA (e.g., "#RRGGBBAA")
             r = Double((int >> 24) & 0xFF) / 255.0
             g = Double((int >> 16) & 0xFF) / 255.0
             b = Double((int >> 8) & 0xFF) / 255.0
             a = Double(int & 0xFF) / 255.0
         default:
             r = 0
             g = 0
             b = 0
             a = 1.0
         }
         
         self.init(red: r, green: g, blue: b, opacity: a)
    }
    
    /// Extension to the Color class to calculate foreground color based on background color luminance
    init(forBackground color: Color) {
        #if os(iOS)
        // For iOS, use UIColor
        let uiColor = UIColor(color)
        let components = uiColor.cgColor.components ?? [0, 0, 0]
        #elseif os(macOS)
        // For macOS, use NSColor
        let nsColor = NSColor(color)
        let components = nsColor.cgColor.components ?? [0, 0, 0]
        #else
        fatalError("Unsupported platform")
        #endif

        let red = components[0]
        let green = components[1]
        let blue = components[2]

        // Formula to calculate relative luminance
        let r = red * 0.2126
        let g = green * 0.7152
        let b = blue * 0.0722

        let lum = r + g + b
        // If luminance is high, return black (dark text on light background), else return white (light text on dark background)
        let colorLevel: Double = lum > 0.7 ? 0.0 : 1.0
        self.init(red: colorLevel, green: colorLevel, blue: colorLevel, opacity: 1)
    }
    
    /// Convert Color to hex string including alpha (#RRGGBBAA).
    /// - Parameter includeAlpha: Whether to include the alpha channel in the hex string.
    /// - Returns: Hex string representation or nil if conversion fails.
    /// Tries multiple color spaces on macOS for better compatibility.
    func toHex(includeAlpha: Bool = true) -> String? {
#if canImport(UIKit)
        // iOS, tvOS, watchOS
        let uiColor = UIColor(self)
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        
        guard uiColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else {
            return nil
        }
#elseif canImport(AppKit)
        // macOS
        let nsColor = NSColor(self)
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        
        // sRGB, not deviceRGB: the saved value must not depend on the display.
        if let rgbColor = nsColor.usingColorSpace(.sRGB) {
            rgbColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        }
        // Fallback to generic RGB
        else {
            nsColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        }
#else
        return nil
#endif
        
        // Round, don't truncate: 17/255 * 255 can be 16.999..., which would save as 16.
        func byte(_ value: CGFloat) -> Int { min(255, max(0, Int((value * 255).rounded()))) }

        if includeAlpha {
            return String(format: "#%02X%02X%02X%02X", byte(red), byte(green), byte(blue), byte(alpha))
        } else {
            return String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
        }
    }
}

