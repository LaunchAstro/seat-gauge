import Foundation
import Testing

import SeatGaugeTestSupport
@testable import SeatGaugeCore

/// The parts folder as the probe reads it, and the light each part gets. Every
/// name here is made up.
@Suite struct FactoryPartsTests {
    static let now = Date(timeIntervalSince1970: 1_790_000_000)

    static func stamp(_ minutesAgo: Double) -> String {
        ISO8601DateFormatter().string(from: now.addingTimeInterval(-minutesAgo * 60))
    }

    static func part(worked: Double? = 5, interval: Double = 60, alerts: Bool = false, hears: String? = nil,
                     state: FactoryPart.State = .ok, written: Double = 1, gone: Bool = false,
                     problem: String? = nil, name: String = "example") -> FactoryPart {
        FactoryPart(id: name, name: name, lastWorked: worked.map { now.addingTimeInterval(-$0 * 60) },
                    interval: interval * 60, alerts: alerts, hears: hears, state: state,
                    written: now.addingTimeInterval(-written * 60), gone: gone, problem: problem)
    }

    static func light(_ part: FactoryPart, fresh: Bool = true) -> String {
        let (light, word) = part.light(now: now, fresh: fresh)
        return "\(light.rawValue) \(word)"
    }

    @Test("green is earned by work inside the part's own interval, never by a running process")
    func green() {
        #expect(Self.light(Self.part()) == "green ok")
        #expect(Self.light(Self.part(worked: 59)) == "green ok")
        #expect(Self.light(Self.part(worked: 61)) == "amber late")
        #expect(Self.light(Self.part(worked: 61, interval: 120)) == "green ok")
        #expect(Self.light(Self.part(worked: nil)) == "amber late")
        // A time ahead of the clock proves nothing.
        #expect(Self.light(Self.part(worked: -30)) == "amber late")
    }

    @Test("red is failed, gone or heard by nobody; amber warns; grey is off on purpose or an old reading")
    func others() {
        #expect(Self.light(Self.part(state: .failed)) == "red failed")
        #expect(Self.light(Self.part(gone: true)) == "red gone")
        // The process is seen to be gone now, however old its file.
        #expect(Self.light(Self.part(written: 600, gone: true)) == "red gone")
        #expect(Self.light(Self.part(alerts: true)) == "red unheard")
        #expect(Self.light(Self.part(alerts: true, hears: "the orchestrator")) == "green ok")
        #expect(Self.light(Self.part(state: .warn)) == "amber warning")
        #expect(Self.light(Self.part(problem: "not JSON")) == "amber unreadable")
        #expect(Self.light(Self.part(worked: nil, alerts: true, state: .off, written: 9_000, gone: true)) == "grey off")
        #expect(Self.light(Self.part(written: 61)) == "grey old")
        #expect(Self.light(Self.part(state: .failed), fresh: false) == "grey old")
    }

    @Test("one light over them all: green only when every part that is on is green")
    func overall() throws {
        func all(_ parts: [FactoryPart], fresh: Bool = true) -> String? {
            FactoryPart.overall(parts, now: Self.now, fresh: fresh).map { "\($0.light.rawValue) \($0.word)" }
        }
        let ok = Self.part(), off = Self.part(state: .off), old = Self.part(written: 90)
        #expect(all([]) == nil)
        #expect(all([ok, off]) == "green ok")
        #expect(all([ok, old]) == "amber 1 to check")
        #expect(all([ok, Self.part(state: .warn)]) == "amber 1 to check")
        #expect(all([ok, Self.part(state: .warn), Self.part(gone: true)]) == "red 1 failed · 1 to check")
        let late = Self.part(worked: nil)
        #expect(all([ok, late, late]) == "amber 2 late")
        #expect(all([ok, late, Self.part(gone: true), Self.part(state: .failed)]) == "red 2 failed · 1 late")
        #expect(all([off]) == "grey off")
        #expect(all([off, old]) == "grey old")
        #expect(all([ok, Self.part(gone: true)], fresh: false) == "grey old")
        let parts = [Self.part(name: "b"), Self.part(state: .off, name: "a"), Self.part(gone: true, name: "z")]
        #expect(FactoryPart.sorted(parts + [Self.part(written: 90, name: "y")], now: Self.now).map(\.name) == ["z", "y", "b", "a"])
    }

    /// The probe's own shell lines run for real over a folder in a scratch
    /// home, with a stand-in for herdr.
    static func read(_ files: [String: String]?, herdr: String? = nil) async throws -> MachineReading {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("parts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appendingPathComponent(".local/state/code-factory/parts")
        try FileManager.default.createDirectory(at: files == nil ? home : folder, withIntermediateDirectories: true)
        for (name, text) in files ?? [:] {
            try Data(text.utf8).write(to: folder.appendingPathComponent(name))
        }
        if files != nil {
            try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("link.json"),
                                                       withDestinationURL: URL(fileURLWithPath: "/etc/hosts"))
        }
        if let herdr {
            let bin = home.appendingPathComponent(".local/bin")
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            let file = bin.appendingPathComponent("herdr")
            try Data(herdr.utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        let environment = ["HOME": home.path, "PATH": home.path + "/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin"]
        return try await MachineProber(runner: RealProcessRunner(), environment: environment).read(.here).get()
    }

    @Test("the probe reads the folder: good, broken, strange and gone parts, one line each, and no link")
    func probe() async throws {
        let recent = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-60))
        let mine = ProcessInfo.processInfo.processIdentifier
        let reading = try await Self.read([
            "watcher.json": """
                { "version": 1, "name": "Example watcher", "project": "example", "kind": "script",
                  "pid": \(mine), "last_worked": "\(recent)", "says": "12 checks,\\nno alerts",
                  "alerts": true, "hears": "the orchestrator", "state": "ok" }
                """,
            "gone.json": #"{ "version": 1, "name": "Example runner", "kind": "script", "pid": 999999, "state": "ok" }"#,
            "half.json": #"{ "version": 1, "name": "Exam"#,
            "later.json": #"{ "version": 2, "name": "Example later" }"#,
            "odd name;.json": "cores 1\nend\n",
            "long.json": #"{ "version": 1, "name": ""# + String(repeating: "x", count: 5_000) + #"" }"#,
            "notes.txt": "not a part",
        ])
        let parts = try #require(reading.parts)
        let now = Date()
        let lights = Dictionary(uniqueKeysWithValues: parts.map { ($0.id, $0.light(now: now).word) })
        #expect(lights == ["watcher.json": "ok", "gone.json": "gone", "half.json": "unreadable",
                           "later.json": "unreadable", "odd_name_.json": "unreadable", "long.json": "unreadable"])
        let watcher = try #require(parts.first { $0.id == "watcher.json" })
        #expect(watcher.name == "Example watcher")
        #expect(watcher.says == "12 checks, no alerts")
        #expect(watcher.hears == "the orchestrator")
        #expect(watcher.interval == FactoryPart.defaultInterval)
        // The machine's own figures are untouched by a file that spells them.
        #expect(reading.cores == ProcessInfo.processInfo.processorCount)
    }

    @Test("no folder is no parts, and herdr is not asked for its workspaces")
    func noFolder() async throws {
        let asked = FileManager.default.temporaryDirectory.appendingPathComponent("asked-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: asked) }
        let herdr = "#!/bin/sh\necho \"$1\" >> '\(asked.path)'\n"
        #expect(try await Self.read(nil, herdr: herdr).parts == nil)
        #expect(try String(contentsOf: asked, encoding: .utf8) == "agent\n")
        _ = try await Self.read([:], herdr: herdr)
        #expect(try String(contentsOf: asked, encoding: .utf8) == "agent\nagent\nworkspace\n")
        #expect(try await Self.read([:]).parts == [])
    }

    @Test("a director or orchestrator shows by its workspace's label, and no other workspace is kept")
    func leads() async throws {
        let herdr = """
            #!/bin/sh
            if [ "$1" = agent ]; then
              echo '{"result":{"agents":[{"workspace_id":"w1","agent_status":"working"},{"workspace_id":"w2","agent_status":"blocked"},{"workspace_id":"w3","agent_status":"working"},{"workspace_id":"w5","agent_status":"idle"}]}}'
            else
              echo '{"result":{"workspaces":[{"workspace_id":"w1","label":"EX-Director-1"},{"workspace_id":"w2","label":"ex-orchestrator"},{"workspace_id":"w3","label":"Private lane"},{"workspace_id":"w4","label":"Old Director"},{"workspace_id":"w5","label":"Orchestrator two"}]}}'
            fi
            """
        let reading = try await Self.read([:], herdr: herdr)
        #expect(reading.agents?.total == 4)
        let parts = try #require(reading.parts)
        #expect(parts.map(\.name) == ["EX-Director-1", "ex-orchestrator", "Orchestrator two"])
        #expect(parts.map { $0.light(now: reading.takenAt).word } == ["ok", "warning", "late"])
        #expect(parts.allSatisfy { $0.kind == .agent })
    }

    @Test("an idle orchestrator keeps the time it was last seen working")
    func remembersWork() {
        var seen: [String: Date] = [:]
        func reading(_ worked: Date?, at: Date, listed: Bool = true) -> MachineReading {
            MachineReading(takenAt: at, cpuUsed: 1, load: [1, 1, 1], cores: 8, ramUsed: 1, ramBytes: 1, diskUsed: 1,
                           diskFreeBytes: 1, agents: nil,
                           parts: listed ? [FactoryPart(id: "herdr:w1", name: "Orchestrator", kind: .agent,
                                                        lastWorked: worked, written: at)] : [])
        }
        let later = Self.now.addingTimeInterval(600)
        _ = reading(Self.now, at: Self.now).rememberingWork(&seen)
        // herdr did not answer one read, which forgets nothing.
        _ = reading(nil, at: Self.now.addingTimeInterval(300), listed: false).rememberingWork(&seen)
        let next = reading(nil, at: later).rememberingWork(&seen)
        #expect(next.parts?.first?.lastWorked == Self.now)
        #expect(next.parts?.first?.light(now: later).word == "ok")
        #expect(next.parts?.first?.light(now: later.addingTimeInterval(3_000)).word == "ok")
        #expect(next.parts?.first?.light(now: later.addingTimeInterval(3_001)).word == "late")
    }

    @Test("machines.json carries the same list, and null for a machine with no parts folder")
    func file() throws {
        func rows(_ parts: [FactoryPart]?) throws -> [String: Any] {
            let reading = MachineReading(takenAt: Self.now, cpuUsed: 1, load: [1, 1, 1], cores: 8, ramUsed: 1, ramBytes: 1,
                                         diskUsed: 1, diskFreeBytes: 1, agents: nil, parts: parts)
            let data = try MachinesFile(machines: [.here], states: [Machine.here.id: .live(reading)], seconds: 5,
                                        now: Self.now).data()
            return try #require((JSON.object(String(decoding: data, as: UTF8.self))?["machines"] as? [[String: Any]])?.first)
        }
        let none = try rows(nil)
        #expect(none["parts"] is NSNull && none["parts_light"] is NSNull)
        let some = try rows([Self.part(name: "a"), Self.part(alerts: true, name: "b")])
        #expect(some["parts_light"] as? String == "red")
        let parts = try #require(some["parts"] as? [[String: Any]])
        #expect(parts.map { $0["name"] as? String } == ["b", "a"])
        #expect(parts.map { $0["light"] as? String } == ["red", "green"])
        #expect(parts.first?["why"] as? String == "unheard")
        #expect(parts.first?["hears"] is NSNull)
    }
}
