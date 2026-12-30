import SwiftUI
#if os(macOS)
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    // Clock is dark whatever the system theme is.
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(configureWindow(_:)),
            name: NSWindow.didBecomeKeyNotification,
            object: nil
        )
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        for window in NSApplication.shared.windows {
            styleWindow(window)
        }
    }

    @objc private func configureWindow(_ notification: Notification) {
        if let window = notification.object as? NSWindow {
            styleWindow(window)
        }
    }

    private func styleWindow(_ window: NSWindow) {
        window.backgroundColor = .hex(0x1E1E1E)
        window.isOpaque = true
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.styleMask.insert(.fullSizeContentView)
        window.isMovableByWindowBackground = true
    }

    // Closing the window leaves the stopwatch running, as in Clock.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) { Store.shared.stopForQuit() }
}
#elseif os(iOS)
import UIKit
#endif

@main
struct SplitsApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    #elseif os(iOS)
    @Environment(\.scenePhase) private var scenePhase

    init() {
        SplitsIOSBridge.bootstrap()
    }
    #endif

    var body: some Scene {
        #if os(macOS)
        Window("Splits", id: "main") {
            StopwatchView()
                .environmentObject(Store.shared)
                .frame(minWidth: 780, minHeight: 560)
        }
        .defaultSize(width: 1024, height: 768)
        .windowStyle(.hiddenTitleBar)
        #else
        WindowGroup {
            MobileRootView()
                .environmentObject(Store.shared)
                .preferredColorScheme(.dark)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        Store.shared.handleForeground()
                    }
                }
                .onOpenURL { url in
                    Store.shared.handleDeepLink(url)
                }
        }
        #endif
    }
}

extension Color {
    #if os(macOS)
    static func adaptive(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }

    static func adaptiveHex(light: Int, dark: Int) -> Color {
        adaptive(light: .hex(light), dark: .hex(dark))
    }
    #else
    static func adaptiveHex(light: Int, dark: Int) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? .hex(dark) : .hex(light)
        })
    }
    #endif
}

#if os(macOS)
extension NSColor {
    static func hex(_ v: Int) -> NSColor {
        NSColor(srgbRed: CGFloat((v >> 16) & 255) / 255,
                green: CGFloat((v >> 8) & 255) / 255,
                blue: CGFloat(v & 255) / 255, alpha: 1)
    }
}
#else
extension UIColor {
    static func hex(_ v: Int) -> UIColor {
        UIColor(red: CGFloat((v >> 16) & 255) / 255,
                green: CGFloat((v >> 8) & 255) / 255,
                blue: CGFloat(v & 255) / 255, alpha: 1)
    }
}
#endif

/// Dark values are measured from the Clock window.
enum Palette {
    #if os(macOS)
    static let background = Color.adaptive(light: .windowBackgroundColor, dark: .hex(0x1E1E1E))
    #else
    static let background = Color.adaptiveHex(light: 0xF5F5F7, dark: 0x000000)
    #endif
    static let button = Color.adaptiveHex(light: 0xE4E4E4, dark: 0x2F2F2F)
    static let buttonPressed = Color.adaptiveHex(light: 0xD2D2D2, dark: 0x464646)
    static let startFill = Color.adaptiveHex(light: 0xD1F7DC, dark: 0x0E3A20)
    static let startPressed = Color.adaptiveHex(light: 0xB4F0C5, dark: 0x16532F)
    static let startText = Color.adaptiveHex(light: 0x167936, dark: 0x39D353)
    static let stopFill = Color.adaptiveHex(light: 0xFADCD9, dark: 0x3C1618)
    static let stopPressed = Color.adaptiveHex(light: 0xF5C2BD, dark: 0x562023)
    static let stopText = Color.adaptiveHex(light: 0xC62828, dark: 0xFF5F57)
    static let line = Color.adaptiveHex(light: 0xDADADA, dark: 0x343434)
    static let caption = Color.adaptiveHex(light: 0x8A8A8A, dark: 0x6E6E6E)
    static let streakFill = Color.adaptiveHex(light: 0xE6F7EA, dark: 0x0D3320)
    static let streakBorder = Color.adaptiveHex(light: 0x7AD992, dark: 0x26A641)
    static let streakAccent = Color.adaptiveHex(light: 0x1A7F37, dark: 0x39D353)
    static let levels: [Color] = [
        .adaptiveHex(light: 0xE6E8EB, dark: 0x2A2A2A),
        .adaptiveHex(light: 0x9BE9A8, dark: 0x0E4429),
        .adaptiveHex(light: 0x40C463, dark: 0x006D32),
        .adaptiveHex(light: 0x30A14E, dark: 0x26A641),
        .adaptiveHex(light: 0x216E39, dark: 0x39D353)
    ]
}
