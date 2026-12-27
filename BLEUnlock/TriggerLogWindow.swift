import Cocoa

final class TriggerLogWindow: NSWindowController, NSWindowDelegate {
    private let textView = NSTextView()
    private var formatEntry: ((TriggerLogEntry) -> String)?
    private var emptyText = ""

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 420),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.minSize = NSSize(width: 640, height: 240)
        window.isReleasedWhenClosed = false
        self.init(window: window)
        window.delegate = self
        configureContent()
    }

    func show(title: String, emptyText: String, entries: [TriggerLogEntry], format: @escaping (TriggerLogEntry) -> String) {
        self.emptyText = emptyText
        formatEntry = format
        window?.title = title
        reload(entries: entries)
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.orderFront(self)
        window?.makeKeyAndOrderFront(self)
    }

    func reload(entries: [TriggerLogEntry]) {
        let lines: [String]
        if entries.isEmpty {
            lines = [emptyText]
        } else {
            lines = entries.reversed().compactMap { formatEntry?($0) }
        }
        textView.string = lines.joined(separator: "\n\n")
        textView.scrollToBeginningOfDocument(nil)
    }

    private func configureContent() {
        guard let contentView = window?.contentView else { return }

        let scrollView = NSScrollView(frame: contentView.bounds)
        scrollView.autoresizingMask = [.width, .height]
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.borderType = .noBorder
        scrollView.autohidesScrollers = true

        textView.frame = scrollView.contentView.bounds
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = true
        textView.font = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: scrollView.contentSize.width,
                                                       height: CGFloat.greatestFiniteMagnitude)

        scrollView.documentView = textView
        contentView.addSubview(scrollView)
    }
}
