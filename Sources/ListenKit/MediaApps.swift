import Foundation

/// Apps that play music, podcasts or video and answer the keyboard's Play/Pause key.
/// Other apps that keep an audio output open (volume tools, mic mixers, call apps) are
/// ignored, so Listen never presses Play/Pause because of them.
public enum MediaApps {
    public static func isMedia(bundleID: String?) -> Bool {
        guard let id = bundleID?.lowercased() else { return false }
        return prefixes.contains { id == $0 || id.hasPrefix($0 + ".") }
    }

    /// The app a playing process belongs to: Chrome's audio comes from a helper process
    /// ("com.google.Chrome.helper"), which belongs to "com.google.Chrome". nil when the
    /// process can't be traced to one app (WebKit's shared audio process).
    public static func appBundleID(forProcess id: String) -> String? {
        guard isMedia(bundleID: id), !id.lowercased().hasPrefix("com.apple.webkit") else { return nil }
        if let range = id.range(of: ".helper", options: .caseInsensitive) { return String(id[..<range.lowerBound]) }
        return id
    }

    /// Browsers, whose players are web pages rather than menus.
    public static func isBrowser(bundleID: String) -> Bool {
        let id = bundleID.lowercased()
        return browsers.contains { id == $0 || id.hasPrefix($0 + ".") }
    }

    /// Which of a player's two controls: the one that pauses or the one that plays.
    public enum Kind: Sendable { case pause, play }

    /// The names media players give their Play/Pause button or menu item: "Pause",
    /// YouTube's "Pause (k)" or "Pause keyboard shortcut k". Not a slideshow's "Pause
    /// slideshow" or a download's "Pause download", which pressing would get wrong.
    public static func isMediaLabel(_ label: String, _ kind: Kind) -> Bool {
        let word = kind == .pause ? "pause" : "play"
        let label = label.lowercased().trimmingCharacters(in: .whitespaces)
        return label == word || label.hasPrefix(word + " (") || label == word + " keyboard shortcut k"
    }

    static let browsers = [
        "com.google.chrome", "com.apple.safari", "org.mozilla.firefox", "com.microsoft.edgemac",
        "com.brave.browser", "company.thebrowser.browser", "com.operasoftware.opera",
        "com.vivaldi.vivaldi", "app.zen-browser.zen",
    ]

    static let prefixes = [
        // Browsers (web players such as Spotify, YouTube, SoundCloud, Netflix).
        "com.google.chrome", "com.apple.safari", "com.apple.webkit", "org.mozilla.firefox",
        "com.microsoft.edgemac", "com.brave.browser", "company.thebrowser.browser",
        "com.operasoftware.opera", "com.vivaldi.vivaldi", "app.zen-browser.zen",
        // Music, podcasts and video apps.
        "com.spotify.client", "com.apple.music", "com.apple.podcasts", "com.apple.tv",
        "com.apple.quicktimeplayerx", "org.videolan.vlc", "com.colliderli.iina",
        "com.tidal.desktop", "com.amazon.music", "com.pandora.desktop", "com.deezer.deezer-desktop",
        "fm.overcast.overcast", "au.com.shiftyjelly.pocketcasts", "com.plexapp.plexamp",
        "com.audible.mac", "com.sindresorhus.youtube-music",
    ]
}
