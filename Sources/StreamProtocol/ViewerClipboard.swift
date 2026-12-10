import Foundation

// Sill Viewer's own clipboard helpers (the Mac client, pull request #66), beside upstream's ClipboardPolicy since
// 0.7.0's merge (2026-12-10). The rules, caps and words both apps share are ClipboardPolicy's; these are only the
// Viewer's: what it subscribes with, whether it may read this Mac's pasteboard, and its menu's words.

extension Clipboard {
    /// Whole when it fits the policy and wire caps, otherwise text alone when that fits.
    public func payload(within limit: Int) -> Data? {
        guard text == nil || text!.utf8.count <= Self.maxTextBytes else { return nil }
        let cap = min(limit, StreamMessage.maxClipboardPayload)
        let whole = Wire.encode(self)
        if !whole.isEmpty, whole.count <= cap { return whole }
        guard image != nil, let text, let fallback = ClipboardPolicy.payload(text: text), fallback.count <= cap else { return nil }
        return fallback
    }
}

extension ClipboardPolicy {
    /// The Viewer's subscription: images too (`accepts` 2) when the host says it has them, else text (`{}`). Nil: the
    /// host shares no clipboard, so no subscription.
    public static func viewerSubscription(hostClipboard: Int?) -> Clipboard? {
        guard hostTakes(hostClipboard) else { return nil }
        return hostTakesImages(hostClipboard) ? Clipboard(accepts: imageGeneration) : Clipboard()
    }

    /// The viewer is used directly: its first new copy may let macOS ask once. A person who
    /// chose Ask must not get a prompt at every polled copy; Deny is never read either.
    public static func viewerMayRead(access: MacAccess) -> Bool {
        access == .allowed || access == .notAsked
    }

    /// The viewer's menu offers a way to allow copies while sharing is on and reads stay blocked.
    public static func viewerNeedsAccessHelp(access: MacAccess, switchOn: Bool) -> Bool {
        switchOn && (access == .asks || access == .denied)
    }

    /// Privacy & Security › Paste from Other Apps.
    public static let pastePrivacyURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Pasteboard")!
}

extension ClipboardPolicy.Copy {
    public static let viewerAccessButton = "Allow Clipboard Access…"
    public static let viewerAccessHint = "Set this app to Allow under Paste from Other Apps in Privacy & Security. Copies from the other Mac still arrive."
}
