import Foundation

/// One light for one part. Green has to be earned by work with a time on it:
/// a process that is only running is never green.
public enum PartLight: String, Equatable, Sendable, Codable, CaseIterable {
    case red, amber, green, grey
}

/// One script or agent of a Code Factory, as its own small file on its
/// machine says (docs/code-factory-parts.md), or an agent herdr runs there in
/// a workspace named for a director or an orchestrator.
public struct FactoryPart: Equatable, Sendable, Codable, Identifiable {
    public enum Kind: String, Equatable, Sendable, Codable { case script, agent }
    /// What the part says of itself. `off` is off on purpose.
    public enum State: String, Equatable, Sendable, Codable { case ok, warn, failed, off }

    /// The file's name, or the workspace's label for one of herdr's.
    public let id: String
    public let name: String
    public let project: String?
    public let kind: Kind
    public let pid: Int?
    /// When it last did something useful, as its own output proves.
    public var lastWorked: Date?
    /// How long it may go without useful work and still be well, in seconds.
    public let interval: TimeInterval
    public let says: String?
    /// Whether it gives alerts, and who gets them.
    public let alerts: Bool
    public let hears: String?
    public let state: State
    /// When the file was last written, by the machine's own file system.
    public let written: Date
    /// It names a process, and that machine runs none by that number.
    public let gone: Bool
    /// Why the file could not be read as a part; nil when it could.
    public let problem: String?

    public static let defaultInterval: TimeInterval = 3600

    public init(id: String, name: String, project: String? = nil, kind: Kind = .script, pid: Int? = nil,
                lastWorked: Date? = nil, interval: TimeInterval = FactoryPart.defaultInterval, says: String? = nil,
                alerts: Bool = false, hears: String? = nil, state: State = .ok, written: Date, gone: Bool = false,
                problem: String? = nil) {
        self.id = id
        self.name = name
        self.project = project
        self.kind = kind
        self.pid = pid
        self.lastWorked = lastWorked
        self.interval = interval
        self.says = says
        self.alerts = alerts
        self.hears = hears
        self.state = state
        self.written = written
        self.gone = gone
        self.problem = problem
    }

    /// The light, and the one word that says why, so it never rests on
    /// colour alone. `fresh` is false when the machine did not answer its
    /// last read, which makes everything it said before old.
    ///
    /// A process seen to be gone counts even over an old file: the file's
    /// writer may have died with it, and that read is this one.
    public func light(now: Date, fresh: Bool = true) -> (light: PartLight, word: String) {
        if problem != nil { return fresh ? (.amber, "unreadable") : (.grey, "old") }
        if state == .off { return (.grey, "off") }
        if !fresh { return (.grey, "old") }
        if gone { return (.red, "gone") }
        if !within(written, now) { return (.grey, "old") }
        if state == .failed { return (.red, "failed") }
        if alerts, hears == nil { return (.red, "unheard") }
        if state == .warn { return (.amber, "warning") }
        guard let lastWorked, within(lastWorked, now) else { return (.amber, "late") }
        return (.green, "ok")
    }

    /// A time ahead of the clock proves nothing, past the few minutes two
    /// machines' clocks may differ by.
    private func within(_ time: Date, _ now: Date) -> Bool {
        (-Self.clockSlack ... interval).contains(now.timeIntervalSince(time))
    }

    static let clockSlack: TimeInterval = 300

    /// One light for all of a machine's parts, with its word, or how many need
    /// a look. Green only when every part that is not off is green, and grey
    /// when none is on or every reading is old. Nil when there are none.
    public static func overall(_ parts: [FactoryPart], now: Date, fresh: Bool = true) -> (light: PartLight, word: String)? {
        guard !parts.isEmpty else { return nil }
        let on = parts.map { $0.light(now: now, fresh: fresh) }.filter { $0.word != "off" }
        if on.isEmpty { return (.grey, "off") }
        if on.allSatisfy({ $0.light == .grey }) { return (.grey, "old") }
        let failed = on.count { $0.light == .red }
        let rest = on.filter { $0.light != .red && $0.light != .green }
        if failed == 0, rest.isEmpty { return (.green, "ok") }
        let counts = [failed > 0 ? "\(failed) failed" : nil,
                      rest.isEmpty ? nil : "\(rest.count) \(rest.allSatisfy { $0.word == "late" } ? "late" : "to check")"]
        return (failed > 0 ? .red : .amber, counts.compactMap { $0 }.joined(separator: " · "))
    }

    /// The ones that need a look first, those that stopped reporting before
    /// those that are well, and the ones off on purpose last; then by name.
    public static func sorted(_ parts: [FactoryPart], now: Date, fresh: Bool = true) -> [FactoryPart] {
        func rank(_ part: FactoryPart) -> Int {
            let (light, word) = part.light(now: now, fresh: fresh)
            return switch light {
            case .red: 0
            case .amber: 1
            case .grey: word == "off" ? 4 : 2
            case .green: 3
            }
        }
        return parts.sorted { (rank($0), $0.name.lowercased(), $0.id) < (rank($1), $1.name.lowercased(), $1.id) }
    }
}

/// The probe's lines for the parts folder, and the reading of what they
/// print. Reading only: nothing here starts, stops or writes anything.
enum FactoryProbe {
    /// The one version of the file this reads.
    static let version = 1
    /// The most files read, as many of herdr's agents shown beside them, and
    /// the most of one file read.
    static let most = 40
    static let bytes = 4096

    /// Run after the line that finds herdr, and silent on a machine with no
    /// parts folder. A file goes out as its time, its name and its text on one
    /// line, so nothing in it can pass for another line of the probe. A link,
    /// or anything else that is not a plain file, is passed over. The processes
    /// are listed after the files are read, so one that starts and writes its
    /// file in between is never taken for gone.
    static let script = [
        #"p="$HOME/.local/state/code-factory/parts"; [ -d "$p" ] || p="#,
        #"[ -n "$p" ] && (cd "$p" && /usr/bin/perl -e 'for (sort glob "*.json") { next if -l $_ || !-f _; last if ++$n > "#
            + "\(most)"
            + #"; my $m = (lstat _)[9]; my $t = ""; if (open my $f, "<", $_) { read $f, $t, "# + "\(bytes)"
            + #" } s/[^A-Za-z0-9._-]/_/g; $t =~ s/[\r\n]+/ /g; print "part $m $_ $t\n" }')"#,
        #"[ -n "$p" ] && echo parts && echo "pids $(ps -axo pid= | tr -s ' \n' ' ')""#,
        #"[ -n "$p" ] && [ -x "$h" ] && printf 'spaces %s\n' "$("$h" workspace list 2>/dev/null | tr -d '\n')""#,
    ]

    /// Every part the lines name, or nil when the machine has no folder.
    static func parts(_ lines: [String], agents: String?, at now: Date) -> [FactoryPart]? {
        guard lines.contains("parts") else { return nil }
        func rest(_ key: String) -> [Substring] {
            lines.filter { $0.hasPrefix(key + " ") }.map { $0.dropFirst(key.count + 1) }
        }
        let pids = Set(rest("pids").first?.split(separator: " ").compactMap { Int($0) } ?? [])
        let files = rest("part").prefix(most).compactMap { part($0, pids: pids) }
        let named = Set(files.map(\.name))
        return files + leads(agents: agents, spaces: rest("spaces").first.map(String.init), at: now)
            .filter { !named.contains($0.name) }
    }

    /// `<seconds> <file name> <text>`. A file that is not a part of this
    /// version still shows, by its file's name, so a broken one is noticed
    /// rather than missing.
    static func part(_ line: Substring, pids: Set<Int>) -> FactoryPart? {
        let words = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
        guard words.count == 3, let written = JSON.date(Double(words[0])) else { return nil }
        let file = String(words[1])
        func broken(_ why: String) -> FactoryPart {
            FactoryPart(id: file, name: text(file, 60) ?? "part", written: written, problem: why)
        }
        guard let object = JSON.object(String(words[2])) else { return broken("the file is not JSON, or is over \(bytes) bytes") }
        guard JSON.int(object["version"]) == version else { return broken("the file is not version \(version)") }
        guard let name = text(object["name"], 60) else { return broken("the file has no name") }
        guard let kind = (object["kind"] as? String).flatMap(FactoryPart.Kind.init) else { return broken("kind is not script or agent") }
        guard let state = (object["state"] as? String).flatMap(FactoryPart.State.init) else {
            return broken("state is not ok, warn, failed or off")
        }
        func given(_ key: String) -> Any? { object[key].flatMap { $0 is NSNull ? nil : $0 } }
        let pid = JSON.int(given("pid")).flatMap { $0 > 0 ? $0 : nil }
        guard given("pid") == nil || pid != nil else { return broken("pid is not a process number") }
        let worked = JSON.date(given("last_worked"))
        guard given("last_worked") == nil || worked != nil else { return broken("last_worked is not a UTC time") }
        let interval = given("interval_seconds").map { JSON.int($0) ?? 0 } ?? Int(FactoryPart.defaultInterval)
        guard (60 ... 7 * 86_400).contains(interval) else { return broken("interval_seconds is not 60 to 604800") }
        let alerts = given("alerts").map { $0 as? Bool } ?? false
        guard let alerts else { return broken("alerts is not true or false") }
        return FactoryPart(id: file, name: name, project: text(object["project"], 60), kind: kind, pid: pid,
                           lastWorked: worked, interval: TimeInterval(interval), says: text(object["says"], 160),
                           alerts: alerts, hears: text(object["hears"], 60), state: state, written: written,
                           gone: pid.map { !pids.isEmpty && !pids.contains($0) } ?? false)
    }

    /// The agents in herdr workspaces whose label holds Director or
    /// Orchestrator, one a workspace, by that label. No other label is kept.
    static func leads(agents: String?, spaces: String?, at now: Date) -> [FactoryPart] {
        guard let agents = agents.flatMap(JSON.object), let spaces = spaces.flatMap(JSON.object),
              let running = (agents["result"] as? [String: Any])?["agents"] as? [[String: Any]],
              let listed = (spaces["result"] as? [String: Any])?["workspaces"] as? [[String: Any]] else { return [] }
        let states = Dictionary(grouping: running) { $0["workspace_id"] as? String ?? "" }
            .mapValues { $0.compactMap { $0["agent_status"] as? String } }
        return listed.compactMap { space in
            guard let label = text(space["label"], 60), let id = space["workspace_id"] as? String,
                  label.range(of: "director|orchestrator", options: [.regularExpression, .caseInsensitive]) != nil,
                  let states = states[id] else { return nil }
            let blocked = states.contains("blocked")
            return FactoryPart(id: "herdr:" + id, name: label, kind: .agent,
                               lastWorked: states.contains("working") ? now : nil,
                               says: blocked ? "waiting on a person" : states.contains("working") ? "working" : "idle",
                               state: blocked ? .warn : .ok, written: now)
        }.prefix(most).map { $0 }
    }

    /// Text from a file, on one line and no longer than `longest`; nil for
    /// none, so an empty `hears` is nobody.
    static func text(_ value: Any?, _ longest: Int) -> String? {
        guard let text = value as? String else { return nil }
        let line = text.split { $0.isWhitespace || $0.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) } }
            .joined(separator: " ")
        return line.isEmpty ? nil : String(line.prefix(longest))
    }
}

extension MachineReading {
    /// herdr says what an agent is doing now, not when it last worked, so an
    /// idle one takes the time an earlier read saw it working. `seen` holds
    /// those times by part, apart from the readings, so a read that herdr did
    /// not answer loses none.
    func rememberingWork(_ seen: inout [String: Date]) -> MachineReading {
        seen = seen.filter { takenAt.timeIntervalSince($0.value) < 7 * 86_400 }
        guard let parts else { return self }
        var next = self
        next.parts = parts.map { part in
            guard part.id.hasPrefix("herdr:") else { return part }
            if let worked = part.lastWorked { seen[part.id] = worked }
            var part = part
            part.lastWorked = seen[part.id]
            return part
        }
        return next
    }
}
