import AppKit
import ListenKit
import SwiftUI

/// What the floating pill shows.
@MainActor @Observable
final class HUDModel {
    enum Phase: Equatable {
        case listening
        case rewriting
        case notice(String)
    }

    var phase: Phase = .listening
    var style: Style = .clean
    var appName = ""
    /// Claude is writing this one, so its text is on its way to Anthropic.
    var withClaude = false
    var live = ""
    var level: Float = 0
}

/// A small pill near the bottom of the screen. It never takes focus, so typing and
/// pasting stay in the app you were using.
@MainActor
final class HUD {
    let model = HUDModel()
    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?

    func show() {
        hideTask?.cancel()
        let panel = self.panel ?? makePanel()
        self.panel = panel
        position(panel)
        panel.orderFrontRegardless()
    }

    func hide(after delay: Duration = .zero) {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            panel?.orderOut(nil)
        }
    }

    func notice(_ text: String, for duration: Duration = .seconds(3)) {
        model.phase = .notice(text)
        show()
        hide(after: duration)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 64),
                            styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let host = NSHostingView(rootView: HUDView(model: model))
        host.sizingOptions = []
        panel.contentView = host
        return panel
    }

    private func position(_ panel: NSPanel) {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 48))
    }
}

private struct HUDView: View {
    let model: HUDModel

    var body: some View {
        HStack(spacing: 12) {
            icon.frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                if !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 13))
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(width: 460, height: 64)
        .glassEffect(.regular, in: .capsule)
    }

    private var title: String {
        switch model.phase {
        case .listening: "Listening · \(model.style.title) for \(model.appName)  ·  Esc to cancel"
        case .rewriting:
            model.withClaude
                ? "Writing \(model.style.title.lowercased()) with Claude…  ·  Esc to skip Claude"
                : "Writing \(model.style.title.lowercased())…"
        case .notice: "Listen"
        }
    }

    private var detail: String {
        switch model.phase {
        case .listening: model.live.isEmpty ? "Speak now" : model.live
        case .rewriting: model.live
        case .notice(let text): text
        }
    }

    @ViewBuilder private var icon: some View {
        switch model.phase {
        case .listening:
            HStack(alignment: .center, spacing: 3) {
                ForEach(0..<4) { i in
                    Capsule()
                        .fill(.red)
                        .frame(width: 4, height: 6 + 20 * CGFloat(model.level) * [0.6, 1, 0.8, 0.5][i])
                }
            }
            .animation(.easeOut(duration: 0.08), value: model.level)
        case .rewriting:
            ProgressView().controlSize(.small)
        case .notice:
            Image(systemName: "waveform").font(.system(size: 18))
        }
    }
}
