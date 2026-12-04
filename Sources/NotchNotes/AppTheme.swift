import AppKit
import MarkdownEngine
import SwiftUI

struct NotchTheme {
    let colorScheme: ColorScheme

    var isLight: Bool {
        colorScheme == .light
    }

    var drawerBackground: Color {
        isLight
            ? Color(red: 0.965, green: 0.967, blue: 0.975).opacity(0.98)
            : Color(red: 0.02, green: 0.02, blue: 0.025).opacity(0.98)
    }

    var drawerBorder: Color {
        isLight ? .black.opacity(0.11) : .white.opacity(0.09)
    }

    var containerBorder: Color {
        isLight ? .black.opacity(0.08) : .white.opacity(0.06)
    }

    var sidebarBackground: Color {
        isLight
            ? Color(red: 0.945, green: 0.948, blue: 0.958)
            : Color(red: 0.045, green: 0.045, blue: 0.055)
    }

    var editorBackground: Color {
        isLight
            ? Color(red: 0.992, green: 0.993, blue: 0.996)
            : Color(red: 0.06, green: 0.06, blue: 0.07)
    }

    var toolbarBackground: Color {
        isLight
            ? Color(red: 0.962, green: 0.965, blue: 0.973)
            : Color(red: 0.055, green: 0.055, blue: 0.065)
    }

    var popoverBackground: Color {
        isLight
            ? Color(red: 0.985, green: 0.987, blue: 0.992).opacity(0.98)
            : Color(red: 0.095, green: 0.098, blue: 0.112).opacity(0.98)
    }

    var separatorColor: Color {
        isLight ? .black.opacity(0.08) : .white.opacity(0.05)
    }

    var primaryInk: Color {
        isLight ? .black : .white
    }

    var inverseInk: Color {
        isLight ? .white : .black
    }

    func ink(_ opacity: CGFloat) -> Color {
        primaryInk.opacity(opacity)
    }

    func ink(dark: CGFloat, light: CGFloat) -> Color {
        primaryInk.opacity(isLight ? light : dark)
    }

    func inverseInk(_ opacity: CGFloat) -> Color {
        inverseInk.opacity(opacity)
    }

    func dragShadowOpacity(_ isDragging: Bool) -> CGFloat {
        guard isDragging else { return 0 }
        return isLight ? 0.14 : 0.36
    }

    static var dynamicMarkdownTheme: MarkdownEditorTheme {
        MarkdownEditorTheme(
            bodyText: dynamicColor(
                light: NSColor(white: 0.12, alpha: 1),
                dark: NSColor(white: 0.92, alpha: 1)
            ),
            mutedText: dynamicColor(
                light: NSColor(white: 0.42, alpha: 1),
                dark: NSColor(white: 0.58, alpha: 1)
            ),
            disabledText: dynamicColor(
                light: NSColor(white: 0.58, alpha: 1),
                dark: NSColor(white: 0.38, alpha: 1)
            ),
            headingMarker: dynamicColor(
                light: NSColor(white: 0.52, alpha: 1),
                dark: NSColor(white: 0.44, alpha: 1)
            ),
            link: NSColor.systemBlue,
            incompleteLink: NSColor.systemBlue.withAlphaComponent(0.75),
            findMatchHighlight: NSColor.systemYellow.withAlphaComponent(0.55),
            findCurrentMatchHighlight: NSColor.systemYellow,
            latexLightModeText: NSColor(white: 0.12, alpha: 1),
            latexDarkModeText: .white,
            strikethroughColor: dynamicColor(
                light: NSColor(white: 0.48, alpha: 1),
                dark: NSColor(white: 0.62, alpha: 1)
            )
        )
    }

    private static func dynamicColor(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            return match == .darkAqua ? dark : light
        }
    }
}
