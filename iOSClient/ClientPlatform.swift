import Foundation
import StreamProtocol
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// The few things the session code (StreamClient and its helpers) needs from the platform, so the
// same files build the iOS app and the Mac client (Sources/MacClient, whose Shared folder links to
// these files). Everything else a platform does differently lives in its own views.

#if canImport(UIKit)
typealias PlatformImage = UIImage
#else
typealias PlatformImage = NSImage
#endif

extension PlatformImage {
    /// A JPEG of the picture, for the connect screen's tiles (`StreamClient.savePreview`).
    func sillJPEGData(quality: CGFloat) -> Data? {
        #if canImport(UIKit)
        return jpegData(compressionQuality: quality)
        #else
        guard let tiff = tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .jpeg, properties: [.compressionFactor: quality])
        #endif
    }

    /// An image of a decoded keyframe at `scale` points per pixel.
    static func sillImage(cgImage: CGImage, scale: CGFloat) -> PlatformImage {
        #if canImport(UIKit)
        return UIImage(cgImage: cgImage, scale: scale, orientation: .up)
        #else
        return NSImage(cgImage: cgImage, size: NSSize(width: CGFloat(cgImage.width) / scale, height: CGFloat(cgImage.height) / scale))
        #endif
    }
}

enum ClientPlatform {
    /// "Noah's iPad", or the Mac's computer name. Main thread first (UIDevice).
    static var deviceName: String {
        #if canImport(UIKit)
        return UIDevice.current.name
        #else
        return Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        #endif
    }

    #if !canImport(UIKit)
    /// The Mac client's screen for a viewport (`Viewport.screen`): the screen of the key window, else the main one, in
    /// pixels and its backing scale; never a phone's. The host reads it for the Virtual Desktop alone. Main thread.
    static func screenFacts() -> ViewportScreen? {
        guard let screen = NSApp.keyWindow?.screen ?? NSScreen.main else { return nil }
        let scale = screen.backingScaleFactor
        return ViewportScreen(pixelWidth: Int((screen.frame.width * scale).rounded()),
                              pixelHeight: Int((screen.frame.height * scale).rounded()), scale: Double(scale), phone: false)
    }
    #endif

    /// What the copy calls this device: "iPhone", "iPad" or "Mac".
    static var deviceWord: String {
        #if canImport(UIKit)
        return UIDevice.current.userInterfaceIdiom == .phone ? "iPhone" : "iPad"
        #else
        return "Mac"
        #endif
    }

    /// "iPad14,1", "iPad16,6 simulator" or "Mac14,9": also what a pairing request gives as the model.
    static var hardwareIdentifier: String {
        #if canImport(UIKit)
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            return "\(simulated) simulator"
        }
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        #else
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        guard size > 0 else { return "Mac" }
        var bytes = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &bytes, &size, nil, 0)
        return String(cString: bytes)
        #endif
    }

    /// Posted when the app comes back to the front after it may have been suspended.
    static var willEnterForeground: Notification.Name {
        #if canImport(UIKit)
        return UIApplication.willEnterForegroundNotification
        #else
        return NSApplication.willBecomeActiveNotification
        #endif
    }

    /// Posted when the app goes to the background, where iOS may suspend it; nil on the Mac, where an
    /// app keeps running whether in front or not.
    static var didEnterBackground: Notification.Name? {
        #if canImport(UIKit)
        return UIApplication.didEnterBackgroundNotification
        #else
        return nil
        #endif
    }

    /// The app is in the background now (iOS); never on the Mac. Main thread.
    static var inBackground: Bool {
        #if canImport(UIKit)
        return UIApplication.shared.applicationState == .background
        #else
        return false
        #endif
    }

    /// The warning haptic (iPhone) and a VoiceOver announcement: a refused menu choice.
    static func warn(announcing text: String) {
        #if canImport(UIKit)
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        UIAccessibility.post(notification: .announcement, argument: text)
        #else
        NSSound.beep()
        if let window = NSApp.keyWindow {
            NSAccessibility.post(element: window, notification: .announcementRequested,
                                 userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
        #endif
    }

    /// A VoiceOver announcement, without the haptic or the beep: a change the person made shown in words
    /// (the Desktop's next display).
    static func announce(_ text: String) {
        #if canImport(UIKit)
        UIAccessibility.post(notification: .announcement, argument: text)
        #else
        if let window = NSApp.keyWindow {
            NSAccessibility.post(element: window, notification: .announcementRequested,
                                 userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
        #endif
    }

    /// The fastest rate this device's screen shows: 120 on ProMotion, 60 elsewhere. Main thread.
    static func screenMaximumFPS() -> Int {
        #if canImport(UIKit)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        // `connectedScenes` is unordered: prefer the scene the user is looking at.
        let screen = (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.screen
        return max(30, screen?.maximumFramesPerSecond ?? 60)
        #else
        let screen = NSApp?.keyWindow?.screen ?? NSScreen.main
        return max(30, screen?.maximumFramesPerSecond ?? 60)
        #endif
    }
}
