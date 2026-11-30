import AppKit

/// Thin progress bar shown at the top of the page while it loads.
final class LoadProgressBar: NSView {
    var progress: Double = 0 {
        didSet { needsDisplay = true }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemRed.setFill()
        NSRect(x: 0, y: 0, width: bounds.width * min(max(progress, 0), 1), height: bounds.height).fill()
    }
}

/// Full-window message shown when the page is slow or failed to load.
final class LoadStatusOverlay: NSView {
    enum State {
        case slow
        case failed(String)
    }

    var onRetry: (() -> Void)?

    private let icon = NSImageView()
    private let spinner = NSProgressIndicator()
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let button = NSButton(title: "Tekrar Dene", target: nil, action: nil)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true

        icon.symbolConfiguration = .init(pointSize: 44, weight: .regular)
        icon.contentTintColor = .secondaryLabelColor
        spinner.style = .spinning
        spinner.controlSize = .regular
        title.font = .systemFont(ofSize: 20, weight: .semibold)
        title.alignment = .center
        detail.font = .systemFont(ofSize: 13)
        detail.textColor = .secondaryLabelColor
        detail.alignment = .center
        detail.preferredMaxLayoutWidth = 420
        button.bezelStyle = .rounded
        button.keyEquivalent = "\r"
        button.target = self
        button.action = #selector(retry)

        let stack = NSStackView(views: [icon, spinner, title, detail, button])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.setCustomSpacing(20, after: detail)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 440),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
    }

    // Swallow clicks so the blank page underneath is not interacted with.
    override func mouseDown(with event: NSEvent) {}

    func show(_ state: State) {
        switch state {
        case .slow:
            icon.isHidden = true
            spinner.isHidden = false
            spinner.startAnimation(nil)
            title.stringValue = "Sayfa yükleniyor…"
            detail.stringValue =
                "İnternet bağlantısı yavaş görünüyor. Sayfa yüklenmeye devam ediyor; isterseniz yeniden deneyebilirsiniz."
        case .failed(let message):
            spinner.stopAnimation(nil)
            spinner.isHidden = true
            icon.isHidden = false
            icon.image = NSImage(systemSymbolName: "wifi.exclamationmark", accessibilityDescription: nil)
            title.stringValue = "YouTube açılamadı"
            detail.stringValue = message
        }
        isHidden = false
    }

    func hide() {
        spinner.stopAnimation(nil)
        isHidden = true
    }

    @objc private func retry() { onRetry?() }
}

/// Turkish, user-facing text for common network errors.
func loadErrorMessage(_ error: Error) -> String {
    let ns = error as NSError
    guard ns.domain == NSURLErrorDomain else { return ns.localizedDescription }
    switch ns.code {
    case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost:
        return "İnternet bağlantısı yok. Bağlantınızı kontrol edip yeniden deneyin."
    case NSURLErrorTimedOut:
        return "Bağlantı zaman aşımına uğradı. İnternet çok yavaş olabilir. Otomatik olarak yeniden deneniyor."
    case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
        return "youtube.com bulunamadı (DNS hatası). Bağlantınızı kontrol edin."
    case NSURLErrorCannotConnectToHost:
        return "YouTube sunucusuna bağlanılamadı. Otomatik olarak yeniden deneniyor."
    default:
        return ns.localizedDescription
    }
}
