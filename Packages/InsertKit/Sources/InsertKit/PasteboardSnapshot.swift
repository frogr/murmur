import AppKit

/// Captures the full contents of a pasteboard so it can be restored after we
/// borrow it for an insertion. Copies data for every type of every item.
public struct PasteboardSnapshot {
    private let items: [[NSPasteboard.PasteboardType: Data]]

    public init(of pasteboard: NSPasteboard) {
        items = (pasteboard.pasteboardItems ?? []).map { item in
            var copied: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    copied[type] = data
                }
            }
            return copied
        }
    }

    public var isEmpty: Bool {
        items.allSatisfy(\.isEmpty)
    }

    public func restore(to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        let restored = items.compactMap { typedData -> NSPasteboardItem? in
            guard !typedData.isEmpty else { return nil }
            let item = NSPasteboardItem()
            for (type, data) in typedData {
                item.setData(data, forType: type)
            }
            return item
        }
        if !restored.isEmpty {
            pasteboard.writeObjects(restored)
        }
    }
}
