import Foundation
import Testing

import SeatGaugeCore
@testable import SeatGauge

/// A machine card's parts, as values.
@Suite @MainActor struct LoadPartsTests {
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

    @Test func everyLightHasAShapeOfItsOwnAndALongListStopsGrowing() {
        #expect(Set(PartLight.allCases.map(\.symbol)).count == PartLight.allCases.count)
        #expect(PartsList.height(parts: 40, factor: 1) == PartsList.height(parts: PartsList.resting, factor: 1))
        #expect(PartsList.height(parts: 40, factor: 2) > PartsList.height(parts: 40, factor: 1))
    }
}
