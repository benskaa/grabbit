import AppKit
import AVFoundation
import Quartz

/// Everything Grabbit has saved, as a grid of thumbnails. Drag a thumbnail into Finder, Premiere or
/// Photoshop to use the file. Double-click opens it, Space shows it in Quick Look, and the context
/// menu shows it in Finder, opens the post it came from or copies a credit line.
final class HistoryWindow: NSObject, NSWindowDelegate, NSToolbarDelegate, NSSearchFieldDelegate,
                           NSCollectionViewDataSource, NSCollectionViewDelegate {
    static let shared = HistoryWindow(history: .shared)

    let history: History
    /// The capture shortcut, for the hint in an empty window.
    var shortcut = "⌃⌥S"
    private(set) var window: NSWindow?
    let collection = GrabCollectionView()
    private let scroll = NSScrollView()
    private let emptyTitle = NSTextField(labelWithString: "")
    private let emptyDetail = NSTextField(wrappingLabelWithString: "")
    private let emptyView = NSStackView()
    private var searchField: NSSearchField?
    private(set) var shown: [Grab] = []
    private var query = ""
    private static let searchItem = NSToolbarItem.Identifier("search")

    init(history: History) {
        self.history = history
        super.init()
        NotificationCenter.default.addObserver(forName: History.didChange, object: history, queue: .main) { [weak self] _ in
            if self?.window?.isVisible == true { self?.reload() }
        }
    }

    func show() {
        if window == nil { build() }
        history.prune()
        reload()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(collection)
    }

    // MARK: Layout

    func build() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 620),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "History"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.minSize = NSSize(width: 460, height: 340)
        window.tabbingMode = .disallowed
        window.toolbarStyle = .unified
        let toolbar = NSToolbar(identifier: "GrabbitHistory")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar

        collection.collectionViewLayout = GridLayout()
        collection.dataSource = self
        collection.delegate = self
        collection.isSelectable = true
        collection.allowsMultipleSelection = true
        collection.backgroundColors = [.controlBackgroundColor]
        collection.register(GrabItem.self, forItemWithIdentifier: GrabItem.identifier)
        // Copy, never move: the file stays in the save folder, and in the history.
        collection.setDraggingSourceOperationMask(.copy, forLocal: false)
        collection.setDraggingSourceOperationMask(.copy, forLocal: true)
        collection.owner = self

        scroll.documentView = collection
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = true
        scroll.backgroundColor = .controlBackgroundColor

        emptyTitle.font = .systemFont(ofSize: 17, weight: .semibold)
        emptyTitle.textColor = .secondaryLabelColor
        emptyTitle.alignment = .center
        emptyDetail.font = .systemFont(ofSize: 13)
        emptyDetail.textColor = .tertiaryLabelColor
        emptyDetail.alignment = .center
        emptyDetail.preferredMaxLayoutWidth = 380
        emptyView.orientation = .vertical
        emptyView.spacing = 6
        emptyView.addArrangedSubview(emptyTitle)
        emptyView.addArrangedSubview(emptyDetail)
        emptyView.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(scroll)
        content.addSubview(emptyView)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: content.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            emptyView.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            emptyView.centerYAnchor.constraint(equalTo: content.centerYAnchor, constant: -20),
            emptyView.widthAnchor.constraint(lessThanOrEqualToConstant: 400),
        ])
        window.contentView = content
        window.setFrameAutosaveName("GrabbitHistory")
        if !window.setFrameUsingName("GrabbitHistory") { window.center() }
        self.window = window
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, HistoryWindow.searchItem]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard identifier == HistoryWindow.searchItem else { return nil }
        let item = NSSearchToolbarItem(itemIdentifier: identifier)
        item.searchField.placeholderString = "Site, account or file name"
        item.searchField.sendsSearchStringImmediately = true
        item.searchField.delegate = self
        item.searchField.target = self
        item.searchField.action = #selector(searched(_:))
        item.preferredWidthForSearchField = 240
        searchField = item.searchField
        return item
    }

    // MARK: Content

    func reload() {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        shown = history.grabs.filter { grab in
            guard !words.isEmpty else { return true }
            let text = grab.searchText
            return words.allSatisfy { text.localizedStandardContains($0) }
        }
        collection.reloadData()
        let count = history.grabs.count
        window?.subtitle = !query.isEmpty ? "\(shown.count) of \(count)" : count == 1 ? "1 grab" : "\(count) grabs"
        emptyView.isHidden = !shown.isEmpty
        if count == 0 {
            emptyTitle.stringValue = "Nothing grabbed yet"
            emptyDetail.stringValue = "Point at a picture or video in your browser and press \(shortcut). It shows up here."
        } else {
            emptyTitle.stringValue = "No matches"
            emptyDetail.stringValue = "Nothing from a site, account or file called \u{201C}\(query)\u{201D}."
        }
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible {
            QLPreviewPanel.shared().reloadData()
        }
    }

    /// Filters the grid, as typing in the search field does.
    func search(_ text: String) {
        searchField?.stringValue = text
        query = text
        reload()
    }

    @objc private func searched(_ sender: NSSearchField) {
        query = sender.stringValue
        reload()
    }

    func controlTextDidChange(_ notification: Notification) {
        if let field = notification.object as? NSSearchField { searched(field) }
    }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { shown.count }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: GrabItem.identifier, for: indexPath)
        if let item = item as? GrabItem, indexPath.item < shown.count {
            item.show(shown[indexPath.item], scale: window?.backingScaleFactor ?? 2)
        }
        return item
    }

    var selected: [Grab] {
        collection.selectionIndexPaths.map(\.item).sorted().compactMap { $0 < shown.count ? shown[$0] : nil }
    }

    /// The files of the selected grabs that are still there.
    var selectedFiles: [URL] { selected.flatMap(\.existing) }

    // MARK: Dragging

    func collectionView(_ collectionView: NSCollectionView, canDragItemsAt indexPaths: Set<IndexPath>, with event: NSEvent) -> Bool {
        !files(at: indexPaths).isEmpty
    }

    /// Every file of every dragged grab, as file URLs: what Finder, Premiere and Photoshop take.
    func collectionView(_ collectionView: NSCollectionView, writeItemsAt indexPaths: Set<IndexPath>,
                        to pasteboard: NSPasteboard) -> Bool {
        let urls = files(at: indexPaths)
        guard !urls.isEmpty else { return false }
        pasteboard.clearContents()
        return pasteboard.writeObjects(urls as [NSURL])
    }

    func files(at indexPaths: Set<IndexPath>) -> [URL] {
        indexPaths.map(\.item).sorted().filter { $0 < shown.count }.flatMap { shown[$0].existing }
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        selectionChanged()
    }

    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) {
        selectionChanged()
    }

    private func selectionChanged() {
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible {
            QLPreviewPanel.shared().reloadData()
        }
    }

    // MARK: Actions

    func contextMenu() -> NSMenu? {
        let grabs = selected
        guard !grabs.isEmpty else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector, enabled: Bool = true) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled
        }
        let files = grabs.flatMap(\.existing)
        add("Open", #selector(openFiles), enabled: !files.isEmpty)
        add("Show in Finder", #selector(showInFinder), enabled: !files.isEmpty)
        add("Quick Look", #selector(quickLook), enabled: !files.isEmpty)
        menu.addItem(.separator())
        add(grabs.count > 1 ? "Open Source Pages" : "Open Source Page", #selector(openPages),
            enabled: grabs.contains { $0.pageURL != nil })
        add(grabs.count > 1 ? "Copy Credits" : "Copy Credit", #selector(copyCredit))
        menu.addItem(.separator())
        add("Remove from History", #selector(remove))
        return menu
    }

    @objc func openFiles() {
        let files = selectedFiles
        guard !files.isEmpty else { NSSound.beep(); return }
        files.prefix(20).forEach { NSWorkspace.shared.open($0) }
    }

    @objc func showInFinder() {
        let files = selectedFiles
        if files.isEmpty { NSSound.beep() } else { NSWorkspace.shared.activateFileViewerSelecting(files) }
    }

    @objc func openPages() {
        var seen = Set<URL>()
        for url in selected.compactMap(\.pageURL) where seen.insert(url).inserted { NSWorkspace.shared.open(url) }
    }

    @objc func copyCredit() {
        let lines = selected.map(\.credit)
        guard !lines.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }

    @objc func remove() {
        history.remove(ids: Set(selected.map(\.id)))
        reload()
    }

    @objc func quickLook() {
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible { panel.orderOut(nil) } else { panel.makeKeyAndOrderFront(nil) }
    }

    func windowWillClose(_ notification: Notification) {
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible {
            QLPreviewPanel.shared().orderOut(nil)
        }
    }
}

/// The grid. Adds double-click, the context menu, keys and Quick Look to NSCollectionView.
final class GrabCollectionView: NSCollectionView, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    weak var owner: HistoryWindow?

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if event.clickCount == 2, indexPathForItem(at: convert(event.locationInWindow, from: nil)) != nil {
            owner?.openFiles()
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let path = indexPathForItem(at: convert(event.locationInWindow, from: nil)) else { return nil }
        if !selectionIndexPaths.contains(path) {
            deselectAll(nil)
            selectItems(at: [path], scrollPosition: [])
        }
        return owner?.contextMenu()
    }

    override func keyDown(with event: NSEvent) {
        let command = event.modifierFlags.contains(.command)
        switch Int(event.keyCode) {
        case 36, 76: owner?.openFiles()                          // Return, Enter
        case 49: owner?.quickLook()                              // Space
        case 51 where command, 117 where command: owner?.remove()  // ⌘⌫, ⌘⌦
        case 31 where command && event.modifierFlags.contains(.option): owner?.showInFinder()
        default: super.keyDown(with: event)
        }
    }

    // Quick Look asks the responder chain who shows what.
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = self
        panel.delegate = self
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { owner?.selectedFiles.count ?? 0 }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        guard let files = owner?.selectedFiles, index < files.count else { return nil }
        return files[index] as NSURL
    }

    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        if event.type == .keyDown { keyDown(with: event); return true }
        return false
    }
}

/// A grid of fixed-size tiles, centred in the window.
final class GridLayout: NSCollectionViewFlowLayout {
    private let margin: CGFloat = 20
    private let spacing: CGFloat = 16
    private var lastWidth: CGFloat = 0

    override init() {
        super.init()
        itemSize = GrabItem.size
        minimumLineSpacing = 22
        minimumInteritemSpacing = spacing
        sectionInset = NSEdgeInsets(top: 20, left: margin, bottom: 24, right: margin)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func prepare() {
        let width = collectionView?.bounds.width ?? 0
        let columns = max(1, Int((width - 2 * margin + spacing) / (itemSize.width + spacing)))
        let used = CGFloat(columns) * itemSize.width + CGFloat(columns - 1) * spacing
        // Rounded down, so rounding never leaves a column out.
        let side = max(margin, ((width - used) / 2).rounded(.down) - 1)
        sectionInset.left = side
        sectionInset.right = side
        lastWidth = width
        super.prepare()
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool {
        newBounds.width != lastWidth || super.shouldInvalidateLayout(forBoundsChange: newBounds)
    }
}

/// One grab in the grid: its thumbnail, the site and account, and the date.
final class GrabItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("GrabItem")
    static let thumbnail = NSSize(width: 188, height: 141)
    static let size = NSSize(width: 188, height: 141 + 44)
    private static let dates: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_" + (Locale.current.region?.identifier ?? "GB"))
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()
    private static var durations: [String: String] = [:]

    private let tile = TileView()
    private let picture = NSImageView()
    private let badge = BadgeView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let dateLabel = NSTextField(labelWithString: "")
    private var grabID: String?

    override func loadView() {
        let root = ItemView(frame: NSRect(origin: .zero, size: GrabItem.size))
        picture.imageScaling = .scaleProportionallyUpOrDown
        picture.imageAlignment = .alignCenter
        picture.translatesAutoresizingMaskIntoConstraints = false
        picture.unregisterDraggedTypes()
        tile.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(picture)
        badge.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(badge)
        for label in [titleLabel, dateLabel] {
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
            label.translatesAutoresizingMaskIntoConstraints = false
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            root.addSubview(label)
        }
        titleLabel.font = .systemFont(ofSize: 12, weight: .medium)
        titleLabel.textColor = .labelColor
        dateLabel.font = .systemFont(ofSize: 11)
        dateLabel.textColor = .secondaryLabelColor
        root.addSubview(tile)
        NSLayoutConstraint.activate([
            tile.topAnchor.constraint(equalTo: root.topAnchor),
            tile.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            tile.widthAnchor.constraint(equalToConstant: GrabItem.thumbnail.width),
            tile.heightAnchor.constraint(equalToConstant: GrabItem.thumbnail.height),
            picture.topAnchor.constraint(equalTo: tile.topAnchor, constant: 6),
            picture.bottomAnchor.constraint(equalTo: tile.bottomAnchor, constant: -6),
            picture.leadingAnchor.constraint(equalTo: tile.leadingAnchor, constant: 6),
            picture.trailingAnchor.constraint(equalTo: tile.trailingAnchor, constant: -6),
            badge.trailingAnchor.constraint(equalTo: tile.trailingAnchor, constant: -8),
            badge.bottomAnchor.constraint(equalTo: tile.bottomAnchor, constant: -8),
            titleLabel.topAnchor.constraint(equalTo: tile.bottomAnchor, constant: 7),
            titleLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 2),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -2),
            dateLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 1),
            dateLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            dateLabel.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -2),
        ])
        view = root
    }

    override var isSelected: Bool {
        didSet { tile.selected = isSelected }
    }

    override var highlightState: NSCollectionViewItem.HighlightState {
        didSet { tile.highlighted = highlightState == .forSelection }
    }

    func show(_ grab: Grab, scale: CGFloat) {
        grabID = grab.id
        titleLabel.stringValue = grab.title
        dateLabel.stringValue = GrabItem.dates.string(from: grab.date)
        let files = grab.existing
        view.toolTip = ([grab.credit] + files.map(\.lastPathComponent)).joined(separator: "\n")
        tile.selected = isSelected
        tile.missing = files.isEmpty
        picture.image = nil
        picture.imageScaling = .scaleProportionallyUpOrDown
        picture.contentTintColor = nil
        if files.isEmpty {
            // On a drive that isn't connected now.
            picture.imageScaling = .scaleNone
            picture.contentTintColor = .tertiaryLabelColor
            picture.image = NSImage(systemSymbolName: "externaldrive.badge.xmark", accessibilityDescription: "Not available")?
                .withSymbolConfiguration(.init(pointSize: 30, weight: .light))
            view.toolTip = grab.credit + "\nThe drive with this file isn't connected."
        }
        if let first = files.first {
            if let image = Thumbnails.shared.cached(first, size: GrabItem.thumbnail) {
                picture.image = image
            } else {
                let id = grab.id
                Thumbnails.shared.load(first, size: GrabItem.thumbnail, scale: scale) { [weak self] image in
                    if self?.grabID == id { self?.picture.image = image }
                }
            }
        }
        let count = files.count > 1 ? "\(files.count)" : nil
        if grab.isVideo, let first = files.first {
            badge.show(symbol: "play.fill", text: GrabItem.durations[first.path] ?? count)
            if GrabItem.durations[first.path] == nil {
                let id = grab.id
                Task {
                    guard let time = try? await AVURLAsset(url: first).load(.duration), time.isNumeric else { return }
                    let seconds = Int(time.seconds.rounded())
                    let text = seconds >= 3600
                        ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
                        : String(format: "%d:%02d", seconds / 60, seconds % 60)
                    await MainActor.run {
                        GrabItem.durations[first.path] = text
                        if self.grabID == id { self.badge.show(symbol: "play.fill", text: text) }
                    }
                }
            }
        } else if let count {
            badge.show(symbol: "square.on.square", text: count)
        } else {
            badge.isHidden = true
        }
    }
}

/// The item's view takes the clicks itself, so the grid handles selection, dragging and double-clicks.
private final class ItemView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }
}

/// The rounded tile behind a thumbnail. An accent ring shows the selection.
final class TileView: NSView {
    var selected = false { didSet { needsDisplay = true } }
    var highlighted = false { didSet { needsDisplay = true } }
    var missing = false { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        guard let layer else { return }
        let accent = NSColor.controlAccentColor
        let fill = selected ? accent.withAlphaComponent(0.16)
            : highlighted ? NSColor.labelColor.withAlphaComponent(0.09)
            : NSColor.labelColor.withAlphaComponent(missing ? 0.03 : 0.055)
        layer.backgroundColor = fill.cgColor
        layer.borderColor = (selected ? accent : NSColor.separatorColor).cgColor
        layer.borderWidth = selected ? 3 : 1 / max(window?.backingScaleFactor ?? 2, 1)
    }
}

/// A small dark pill on a thumbnail: a symbol and a number, like ▶ 0:42 for a video or 3 for a post with three files.
final class BadgeView: NSView {
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let stack = NSStackView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.6).cgColor
        icon.contentTintColor = .white
        icon.symbolConfiguration = .init(pointSize: 8, weight: .bold)
        label.font = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        label.textColor = .white
        stack.orientation = .horizontal
        stack.spacing = 3
        stack.edgeInsets = NSEdgeInsets(top: 2, left: 6, bottom: 2, right: 7)
        stack.addArrangedSubview(icon)
        stack.addArrangedSubview(label)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: 18),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(symbol: String, text: String?) {
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        label.stringValue = text ?? ""
        label.isHidden = text == nil
        isHidden = false
    }
}
