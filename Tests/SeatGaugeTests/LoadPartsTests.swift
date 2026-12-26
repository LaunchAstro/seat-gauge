import AppKit
import Foundation
import Testing

import SeatGaugeCore
@testable import SeatGauge

/// A machine card's parts, as values.
@Suite(.serialized, .sharedMirror) @MainActor struct LoadPartsTests {
    static let now = Date(timeIntervalSince1970: 1_790_000_000)

    static func reading(_ parts: [FactoryPart]?) -> MachineReading {
        MachineReading(takenAt: now, cpuUsed: 1, load: [1, 1, 1], cores: 8, ramUsed: 1, ramBytes: 1, diskUsed: 1,
                       diskFreeBytes: 1, agents: nil, parts: parts)
    }

    static let parts = [
        FactoryPart(id: "a", name: "Example watcher", lastWorked: now.addingTimeInterval(-240), says: "12 checks",
                    alerts: true, hears: "the orchestrator", written: now),
        FactoryPart(id: "b", name: "Example runner", alerts: true, written: now),
    ]

    @Test func eachPartIsALineAndTheHeaderHasOneLight() {
        let card = MachineCard.make(.here, state: .live(Self.reading(Self.parts)), now: Self.now)
        #expect(card.parts.map(\.name) == ["Example runner", "Example watcher"])
        #expect(card.parts.map(\.word) == ["unheard", "ok"])
        #expect(card.parts.map(\.worked) == ["no work seen", "4m ago"])
        #expect(card.parts[0].help.contains("nobody hears its alerts"))
        #expect(card.partsMark == .init(light: .red, word: "1 failed"))
    }

    @Test func noFolderDrawsNothingAndASilentMachineIsOld() {
        let none = MachineCard.make(.here, state: .live(Self.reading(nil)), now: Self.now)
        #expect(none.parts.isEmpty && none.partsMark == nil)
        let silent = MachineCard.make(.here, state: .unreachable(reason: "no answer", last: Self.reading(Self.parts)), now: Self.now)
        #expect(silent.parts.map(\.light) == [.grey, .grey])
        #expect(silent.partsMark == .init(light: .grey, word: "parts old"))
    }

    /// The panel on LOAD with `parts` on its one machine, laid out by the real
    /// window; the mirror goes back as it was.
    static func panel(_ parts: [FactoryPart]?, width: CGFloat? = nil,
                      _ body: (WindowController, () async throws -> Void) async throws -> Void) async throws {
        _ = NSApplication.shared
        let mirror = GaugeMirror.shared
        let was = (mirror.tab, mirror.machines, mirror.machineStates, mirror.loadView)
        let name = "SeatGaugeLoadParts-\(UUID().uuidString)"
        let store = StateStore(file: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("\(name).json"))
        defer {
            (mirror.tab, mirror.machines, mirror.machineStates) = (was.0, was.1, was.2)
            try? mirror.choose(loadView: was.3, store: store)
            mirror.hoveredMachine = nil
            try? FileManager.default.removeItem(at: store.file)
            UserDefaults.standard.removeObject(forKey: "NSWindow Frame \(name)")
        }
        try mirror.choose(loadView: .bars, store: store)
        mirror.machines = [.here]
        mirror.machineStates = [Machine.here.id: .live(reading(parts))]
        mirror.tab = .load
        let built = WindowController(autosaveName: name, rootView: Root())
        defer { built.window.close() }
        built.show()
        if let width {
            var frame = built.window.frame
            frame.size.width = width
            built.window.setFrame(frame, display: true)
        }
        let settle = {
            built.refit()
            try await Task.sleep(for: .milliseconds(300))
        }
        try await settle()
        try await body(built, settle)
    }

    static let many = (0..<9).map { FactoryPart(id: "\($0)", name: "Example \($0)", written: now) }

    /// The parts list on the window, when one is drawn.
    static func list(in window: NSWindow) -> NSScrollView? {
        VerticalLists.all.allObjects.first { $0.window === window && $0.identifier?.rawValue == SeatGauge.Tab.load.title }
    }

    @Test func partsHoverAndLinesNeverChangeThePanelsHeight() async throws {
        var bare: CGFloat = 0
        try await Self.panel(nil) { built, settle in
            bare = built.window.contentLayoutRect.height
            GaugeMirror.shared.hoveredMachine = Machine.here.id
            try await settle()
            #expect(Self.list(in: built.window) == nil, "a machine with no parts keeps its bars")
        }
        try await Self.panel(Self.many) { built, settle in
            let mirror = GaugeMirror.shared
            func height() -> CGFloat { built.window.contentLayoutRect.height }
            #expect(bare > 0 && abs(height() - bare) < 1)
            #expect(Self.list(in: built.window) == nil)
            let store = StateStore(file: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("lines-\(UUID()).json"))
            defer { try? FileManager.default.removeItem(at: store.file) }
            try mirror.choose(loadView: .lines, store: store)
            try await settle()
            #expect(abs(height() - bare) < 1)
            mirror.hoveredMachine = Machine.here.id
            try await settle()
            #expect(abs(height() - bare) < 1)
            let list = try #require(Self.list(in: built.window))
            #expect(list.contentView.bounds.height > 40)
            #expect((list.documentView?.frame.height ?? 0) > list.contentView.bounds.height, "nine parts scroll")
            mirror.hoveredMachine = nil
            try await settle()
            #expect(Self.list(in: built.window) == nil)
        }
    }

    @Test func theSwitchNeverWidensANarrowWindow() async throws {
        try await Self.panel(Self.many, width: 100) { built, settle in
            let mirror = GaugeMirror.shared
            #expect(!mirror.switchWords)
            let onLoad = (mirror.chromeMinimum, built.window.frame.width)
            mirror.tab = .seats
            try await settle()
            #expect(abs(mirror.chromeMinimum - onLoad.0) < 1)
            #expect(abs(built.window.frame.width - onLoad.1) < 1)
            mirror.tab = .load
            var frame = built.window.frame
            frame.size.width = 700
            built.window.setFrame(frame, display: true)
            try await settle()
            #expect(mirror.switchWords)
        }
    }

    @Test func theChoiceIsRememberedAndStartsOnBars() throws {
        let store = StateStore(file: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("view-\(UUID()).json"))
        defer { try? FileManager.default.removeItem(at: store.file) }
        let mirror = GaugeMirror.shared
        let was = mirror.loadView
        defer { try? mirror.choose(loadView: was, store: store) }
        #expect(store.load().loadView == .bars)
        try mirror.choose(loadView: .lines, store: store)
        #expect(mirror.loadView == .lines && store.load().loadView == .lines)
        try mirror.choose(loadView: .bars, store: store)
        try store.update { $0.loadView = .lines }
        mirror.readLoadView(store)
        #expect(mirror.loadView == .lines)
        for text in ["{}", #"{"loadView": 3}"#, #"{"loadView": "pie"}"#] {
            #expect(try JSONDecoder().decode(AppState.self, from: Data(text.utf8)).loadView == .bars, "\(text)")
        }
    }

    @Test func voiceOverReadsEveryPartWithNoHover() async throws {
        try await Self.panel(Self.parts) { built, _ in
            let said = Self.spoken(under: built.window.contentView)
            #expect(said.contains { $0.hasSuffix("parts, red: 1 failed") }, "\(said)")
            for part in ["Example runner, unheard, no work seen", "Example watcher, ok, 12 checks, 4m ago"] {
                #expect(said.contains(part), "\(part) not in \(said)")
            }
        }
    }

    /// Every label and text in the accessibility tree.
    static func spoken(under element: Any?) -> [String] {
        guard let element = element as? NSObject else { return [] }
        func get(_ name: String) -> Any? {
            element.responds(to: Selector(name)) ? element.perform(Selector(name))?.takeUnretainedValue() : nil
        }
        return [get("accessibilityLabel"), get("accessibilityValue")].compactMap { $0 as? String }.filter { !$0.isEmpty }
            + (get("accessibilityChildren") as? [Any] ?? []).flatMap { spoken(under: $0) }
    }

    @Test func everyLightHasAShapeOfItsOwn() {
        #expect(Set(PartLight.allCases.map(\.symbol)).count == PartLight.allCases.count)
    }
}
