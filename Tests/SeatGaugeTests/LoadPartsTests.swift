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
        #expect(card.partsMark == .init(light: .red, word: "parts failed"))
    }

    @Test func noFolderDrawsNothingAndASilentMachineIsOld() {
        let none = MachineCard.make(.here, state: .live(Self.reading(nil)), now: Self.now)
        #expect(none.parts.isEmpty && none.partsMark == nil)
        let silent = MachineCard.make(.here, state: .unreachable(reason: "no answer", last: Self.reading(Self.parts)), now: Self.now)
        #expect(silent.parts.map(\.light) == [.grey, .grey])
        #expect(silent.partsMark == .init(light: .grey, word: "parts old"))
    }

    @Test func aLoadTabTallerByItsPartsIsNobodysChosenHeight() async throws {
        _ = NSApplication.shared
        let mirror = GaugeMirror.shared
        let was = (mirror.tab, mirror.machines, mirror.machineStates)
        let name = "SeatGaugeLoadParts-\(UUID().uuidString)"
        defer {
            (mirror.tab, mirror.machines, mirror.machineStates) = was
            for key in ["NSWindow Frame \(name)", "\(name) chosen height"] { UserDefaults.standard.removeObject(forKey: key) }
        }
        mirror.machines = [.here]
        let many = (0..<9).map { FactoryPart(id: "\($0)", name: "Example \($0)", written: Self.now) }
        mirror.machineStates = [Machine.here.id: .live(Self.reading(many))]
        mirror.tab = .seats
        let first = WindowController(autosaveName: name, rootView: Root())
        first.show()
        first.refit()
        try await Task.sleep(for: .milliseconds(300))
        let seats = first.window.contentLayoutRect.height
        mirror.tab = .load
        try await Task.sleep(for: .milliseconds(300))
        #expect(first.window.contentLayoutRect.height > seats + 60)
        // A drag of the width alone, then a quit with LOAD open.
        first.startDrag()
        first.endDrag()
        #expect(first.panelHeight.chosen == nil)
        try await Task.sleep(for: .milliseconds(300))
        first.window.saveFrame(usingName: name)
        first.window.close()

        mirror.tab = .seats
        let second = WindowController(autosaveName: name, rootView: Root())
        defer { second.window.close() }
        #expect(second.restoredSavedFrame)
        #expect(second.panelHeight.chosen == nil)
        second.show()
        second.refit()
        try await Task.sleep(for: .milliseconds(300))
        #expect(abs(second.window.contentLayoutRect.height - seats) < 1)
    }

    @Test func everyLightHasAShapeOfItsOwnAndALongListStopsGrowing() {
        #expect(Set(PartLight.allCases.map(\.symbol)).count == PartLight.allCases.count)
        #expect(PartsList.height(parts: 40, factor: 1) == PartsList.height(parts: PartsList.resting, factor: 1))
        #expect(PartsList.height(parts: 40, factor: 2) > PartsList.height(parts: 40, factor: 1))
    }
}
