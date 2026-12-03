import AppKit
import SwiftUI

/// AppKit registers the window's content view so Finder can negotiate a
/// file drop even while the island is compact and the SwiftUI panel is hidden.
final class FinderDropHost<Content: View>: NSHostingView<Content> {
    var receiveFiles: (([URL]) -> Bool)?
    var targetChanged: ((Bool) -> Void)?
    private var acceptsDrag = false

    func registerFileDrops() {
        registerForDraggedTypes([.fileURL])
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        acceptsDrag = sender.draggingSourceOperationMask.contains(.copy)
            && sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self],
                 options: [.urlReadingFileURLsOnly: true])
        targetChanged?(acceptsDrag)
        return acceptsDrag ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        acceptsDrag ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        clearDrag()
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        clearDrag()
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        acceptsDrag
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { clearDrag() }
        guard acceptsDrag,
              let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                  options: [.urlReadingFileURLsOnly: true]) as? [URL] else { return false }
        return receiveFiles?(urls) == true
    }

    private func clearDrag() {
        acceptsDrag = false
        targetChanged?(false)
    }
}
