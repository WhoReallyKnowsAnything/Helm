import AppKit
import Testing
@testable import Helm

/// One assistant message is one filled row, even when it holds a table or a fenced code block.
@MainActor
struct ClaudeRowFillTests {
    private static let table = "| a | b |\n|---|---|\n| 1 | 2 |\n| 3 | 4 |"
    private static let code = "```swift\nlet x = 1\nlet y = 2\n```"
    private static let long = String(repeating: "word ", count: 80)

    /// Draws one message offscreen and counts the pixels in the row's left padding (outside any nested box) that are not the row fill.
    private func gaps(_ markdown: String, width: CGFloat = 600, inProgress: Bool = false) throws -> Int {
        let scroll = TranscriptTextView.makeScrollView()
        scroll.frame = NSRect(x: 0, y: 0, width: width, height: 700)
        let items: [ConversationItem] = [.assistant(id: "a", text: markdown, inProgress: inProgress)]
        TranscriptTextView.render(scroll, coordinator: TranscriptTextView.Coordinator(), items: items, accent: Ink.accent, expanded: [])
        let view = try #require(scroll.documentView as? NSTextView)
        view.layoutManager?.ensureLayout(for: view.textContainer!)
        let used = view.layoutManager!.usedRect(for: view.textContainer!)
        view.frame.size.height = ceil(used.maxY) + 20
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.displayIgnoringOpacity(view.bounds, in: try #require(NSGraphicsContext(bitmapImageRep: rep)))
        let scale = rep.pixelsWide / Int(view.bounds.width)
        let x = (Int(view.textContainerInset.width) + 2) * scale
        let top = Int(view.textContainerInset.height) * scale
        let fill = try #require(NSColor(Ink.claudeRowFill).usingColorSpace(.deviceRGB))
        let column = (0..<Int(used.height) * scale).compactMap { rep.colorAt(x: x, y: top + $0) }
        return column.dropFirst(4).dropLast(4).filter { c in
            guard let c = c.usingColorSpace(.deviceRGB) else { return true }
            return abs(c.redComponent - fill.redComponent) > 0.02 || abs(c.greenComponent - fill.greenComponent) > 0.02
                || abs(c.blueComponent - fill.blueComponent) > 0.02
        }.count
    }

    /// TextKit may hand a paragraph run its own copy of the row block (a paragraph style copy copies its blocks).
    /// Two copies of one row block must still draw as one fill.
    @Test func copiedRowBlockStillDrawsOneFill() throws {
        let scroll = TranscriptTextView.makeScrollView()
        scroll.frame = NSRect(x: 0, y: 0, width: 600, height: 700)
        let md = "before\n\n\(Self.table)\n\nafter\n\nlast"
        TranscriptTextView.render(scroll, coordinator: TranscriptTextView.Coordinator(),
                                  items: [.assistant(id: "a", text: md, inProgress: false)], accent: Ink.accent, expanded: [])
        let view = try #require(scroll.documentView as? NSTextView)
        let storage = try #require(view.textStorage)
        let split = (storage.string as NSString).range(of: "after").location
        var copies: [NSTextBlock] = []
        storage.beginEditing()
        storage.enumerateAttribute(.paragraphStyle, in: NSRange(location: split, length: storage.length - split)) { value, range, _ in
            guard let style = (value as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle, let outer = style.textBlocks.first else { return }
            if copies.isEmpty { copies.append(outer.copy() as! NSTextBlock) }
            style.textBlocks = [copies[0]] + style.textBlocks.dropFirst()
            storage.addAttribute(.paragraphStyle, value: style, range: range)
        }
        storage.endEditing()
        view.layoutManager?.ensureLayout(for: view.textContainer!)
        let used = view.layoutManager!.usedRect(for: view.textContainer!)
        view.frame.size.height = ceil(used.maxY) + 20
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.displayIgnoringOpacity(view.bounds, in: try #require(NSGraphicsContext(bitmapImageRep: rep)))
        let scale = rep.pixelsWide / Int(view.bounds.width)
        let x = (Int(view.textContainerInset.width) + 2) * scale, top = Int(view.textContainerInset.height) * scale
        let column = (0..<Int(used.height) * scale).compactMap { rep.colorAt(x: x, y: top + $0)?.alphaComponent }
        #expect(column.dropFirst(4).dropLast(4).allSatisfy { $0 > 0.99 }, "transparent rows in the fill column")
        var dark = 0
        let reference = rep.colorAt(x: x, y: top + 20)
        for y in 8..<Int(used.height) * scale - 8 {
            guard let c = rep.colorAt(x: x, y: top + y), let r = reference else { continue }
            if abs(c.redComponent - r.redComponent) > 0.01 { dark += 1 }
        }
        #expect(dark == 0, "off-fill pixels: \(dark)")
    }

    /// Layout is lazy: only what is on screen is laid out. The row fill must not depend on how far layout has got.
    @Test(arguments: [0, 1, 2]) func lazyLayoutKeepsOneFill(_ step: Int) throws {
        let styled = "| Form | When | Helm now shows |\n|---|:-:|--:|\n| **bold** `code` | *when* | [link](https://a.b) text |\n| plain | ~~x~~ | `y` |"
        let md = "intro\n\n\(styled)\n\nafter \(Self.long)\n\n\(Self.long)\n\n\(Self.long)\n\nend"
        let scroll = TranscriptTextView.makeScrollView()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 330), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = scroll
        window.alphaValue = 0
        window.orderFrontRegardless()
        TranscriptTextView.render(scroll, coordinator: TranscriptTextView.Coordinator(),
                                  items: [.assistant(id: "a", text: md, inProgress: false)], accent: Ink.accent, expanded: [])
        let view = try #require(scroll.documentView as? NSTextView)
        let layout = try #require(view.layoutManager)
        layout.invalidateLayout(forCharacterRange: NSRange(location: 0, length: view.textStorage!.length), actualCharacterRange: nil)
        layout.invalidateDisplay(forCharacterRange: NSRange(location: 0, length: view.textStorage!.length))
        scroll.contentView.scroll(to: NSPoint(x: 0, y: CGFloat(step) * 60))
        scroll.reflectScrolledClipView(scroll.contentView)
        let rep = try #require(scroll.bitmapImageRepForCachingDisplay(in: scroll.bounds))
        scroll.cacheDisplay(in: scroll.bounds, to: rep)
        let scale = rep.pixelsWide / Int(scroll.bounds.width)
        let x = (Int(view.textContainerInset.width) + 2) * scale
        var reference: NSColor?
        var bad = 0
        for y in 40..<(Int(scroll.bounds.height) - 40) {
            guard let c = rep.colorAt(x: x, y: y * scale)?.usingColorSpace(.deviceRGB) else { continue }
            if reference == nil { reference = c }
            if abs(c.redComponent - reference!.redComponent) > 0.01 { bad += 1 }
        }
        #expect(bad == 0, "off-fill pixels: \(bad)")
    }

    /// The live split is stale layout of a replaced row (the seam itself cannot be reproduced offscreen). A render that replaces rows
    /// must lay out the replaced range, even when the view is scrolled away from the bottom and would not need it on screen.
    @Test func renderLaysOutTheReplacedRange() throws {
        let scroll = TranscriptTextView.makeScrollView()
        scroll.frame = NSRect(x: 0, y: 0, width: 600, height: 300)
        let coordinator = TranscriptTextView.Coordinator()
        var items = TranscriptPerformanceTests.transcript(rows: 60)
        TranscriptTextView.render(scroll, coordinator: coordinator, items: items, accent: Ink.accent, expanded: [])
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        scroll.stuck = false
        items = TranscriptPerformanceTests.appendToLast(items, "\n\n" + Self.table + "\n\nmore text after the table")
        TranscriptTextView.render(scroll, coordinator: coordinator, items: items, accent: Ink.accent, expanded: [])
        let view = try #require(scroll.documentView as? NSTextView)
        let layout = try #require(view.layoutManager)
        #expect(layout.firstUnlaidCharacterIndex() == view.textStorage!.length)
    }

    @Test func plainParagraphsKeepOneFill() throws {
        #expect(try gaps("before\n\nmiddle\n\nafter") == 0)
    }

    @Test(arguments: [
        "before\n\n\(ClaudeRowFillTests.table)\n\nafter",
        "before\n\n\(ClaudeRowFillTests.code)\n\nafter",
        "\(ClaudeRowFillTests.code)\n\nafter",
        "before\n\n\(ClaudeRowFillTests.table)",
        "a\n\n\(ClaudeRowFillTests.code)\n\nb\n\n\(ClaudeRowFillTests.table)\n\nc\n\n\(ClaudeRowFillTests.code)\n\nd",
        "- item\n\n  \(ClaudeRowFillTests.code)\n\n- next\n\nafter",
        "> quote\n\n\(ClaudeRowFillTests.code)\n\nafter\n\n---\n\nend",
    ]) func blocksKeepOneFill(_ markdown: String) throws {
        #expect(try gaps(markdown) == 0, "\(markdown)")
    }

    @Test(arguments: [(CGFloat(250), false), (CGFloat(1100), false), (CGFloat(600), true)])
    func widthsAndStreamingKeepOneFill(_ width: CGFloat, _ inProgress: Bool) throws {
        let md = "\(Self.long)\n\n\(Self.code)\n\n\(Self.long)\n\n\(Self.table)\n\n\(Self.long)"
        #expect(try gaps(md, width: width, inProgress: inProgress) == 0)
    }

    /// The live path: the window is open while the message arrives in parts and is drawn after every part.
    @Test(arguments: [40, 150, 400]) func streamingInChunksKeepsOneFill(_ chunk: Int) throws {
        let styled = "| Form | When | Helm now shows |\n|---|:-:|--:|\n| **bold** `code` | *when* | [link](https://a.b) text |\n| plain | ~~x~~ | `y` |"
        let md = "intro \(Self.long)\n\n\(styled)\n\nafter \(Self.long)\n\n```markdown\n\(styled)\n```\n\nend \(Self.long)"
        let scroll = TranscriptTextView.makeScrollView()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = scroll
        window.alphaValue = 0
        window.orderFrontRegardless()
        let coordinator = TranscriptTextView.Coordinator()
        let view = try #require(scroll.documentView as? NSTextView)
        var shown = 0
        while shown < md.count {
            shown = min(md.count, shown + chunk)
            let text = String(md.prefix(shown))
            TranscriptTextView.render(scroll, coordinator: coordinator, items: [.assistant(id: "a", text: text, inProgress: shown < md.count)],
                                      accent: Ink.accent, expanded: [])
            scroll.layoutSubtreeIfNeeded()
            let rep = try #require(scroll.bitmapImageRepForCachingDisplay(in: scroll.bounds))
            scroll.cacheDisplay(in: scroll.bounds, to: rep)
        }
        view.layoutManager?.ensureLayout(for: view.textContainer!)
        scroll.layoutSubtreeIfNeeded()
        var fill: NSColor?
        var bad = 0
        let rowTop = view.textContainerInset.height, rowBottom = view.frame.height - view.textContainerInset.height
        for offset in stride(from: CGFloat(0), through: max(0, view.frame.height - 500), by: 53) {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: offset))
            scroll.reflectScrolledClipView(scroll.contentView)
            let rep = try #require(scroll.bitmapImageRepForCachingDisplay(in: scroll.bounds))
            scroll.cacheDisplay(in: scroll.bounds, to: rep)
            let scale = rep.pixelsWide / Int(scroll.bounds.width)
            let x = (Int(view.textContainerInset.width) + 2) * scale
            for y in 0..<Int(scroll.bounds.height) {
                let docY = offset + CGFloat(y)
                guard docY > rowTop + 14, docY < rowBottom - 14,
                      let c = rep.colorAt(x: x, y: y * scale)?.usingColorSpace(.deviceRGB) else { continue }
                if fill == nil { fill = c }
                if abs(c.redComponent - fill!.redComponent) > 0.01 || abs(c.blueComponent - fill!.blueComponent) > 0.01 { bad += 1 }
            }
        }
        #expect(bad == 0, "off-fill pixels: \(bad)")
    }

    /// A scroll view in a window, scrolled in steps; what is on screen is checked at the row's left edge.
    @Test(arguments: [ConversationFont.default, ConversationFont(family: "Helvetica Neue", size: 16), ConversationFont(family: "Times New Roman", size: 11)])
    func scrollingKeepsOneFill(_ font: ConversationFont) throws {
        let styled = "| Form | When | Helm now shows |\n|---|:-:|--:|\n| **bold** `code` | *when* | [link](https://a.b) text |\n| plain | ~~x~~ | `y` |"
        let md = "\(Self.long)\n\n\(Self.code)\n\n\(Self.long)\n\n\(styled)\n\n\(Self.long)\n\n```markdown\n\(styled)\n```\n\n\(Self.long)"
        let scroll = TranscriptTextView.makeScrollView()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = scroll
        window.alphaValue = 0
        window.orderFrontRegardless()
        TranscriptTextView.render(scroll, coordinator: TranscriptTextView.Coordinator(),
                                  items: [.assistant(id: "a", text: md, inProgress: false)], accent: Ink.accent, expanded: [], font: font)
        let view = try #require(scroll.documentView as? NSTextView)
        view.layoutManager?.ensureLayout(for: view.textContainer!)
        scroll.layoutSubtreeIfNeeded()
        // The first on-screen row pixel is the reference fill: a window shifts the colour space slightly.
        var fill: NSColor?
        let rowTop = view.textContainerInset.height, rowBottom = view.frame.height - view.textContainerInset.height
        var bad: [CGFloat] = []
        for offset in stride(from: CGFloat(0), through: view.frame.height - 300, by: 37) {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: offset))
            scroll.reflectScrolledClipView(scroll.contentView)
            let rep = try #require(scroll.bitmapImageRepForCachingDisplay(in: scroll.bounds))
            scroll.cacheDisplay(in: scroll.bounds, to: rep)
            let scale = rep.pixelsWide / Int(scroll.bounds.width)
            let x = (Int(view.textContainerInset.width) + 2) * scale
            for y in 0..<Int(scroll.bounds.height) {
                let docY = offset + CGFloat(y)
                guard docY > rowTop + 14, docY < rowBottom - 14,
                      let c = rep.colorAt(x: x, y: y * scale)?.usingColorSpace(.deviceRGB) else { continue }
                if fill == nil { fill = c }
                if abs(c.redComponent - fill!.redComponent) > 0.01 || abs(c.blueComponent - fill!.blueComponent) > 0.01 { bad.append(docY) }
            }
        }
        #expect(bad.isEmpty, "off-fill document y: \(bad.prefix(10))")
    }
}
