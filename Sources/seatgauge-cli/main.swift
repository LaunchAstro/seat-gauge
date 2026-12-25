import Foundation
import SeatGaugeCore

// The app's core, headless. `read` prints every seat's outcome, `record`
// writes what the parsers read of one seat's reply to a private file in
// `.scratch/recordings/`, `watch` runs the panel's own poll
// loop with nothing drawn, and `spend` runs the roll-up once over the real
// transcripts and says what it found. `login` signs one seat in. `machines`
// reads each machine's load once.

/// The seats when there is no `seats.json` to follow: the template's, so the
/// CLI never reads a seat without its own profile.
let templateSeats: [Seat] = (try? ConfigLoader.decode(Data(ConfigLoader.template.utf8)).seats) ?? []

/// A seat read just now, as one view.
func view(_ seat: Seat, _ state: SeatState, now: Date) -> SeatView {
    SeatView(id: seat.id, seat: seat, snapshot: Snapshot(states: [seat.id: state], order: [seat.id]), now: now)
}

/// `seats.json` at `path`, or the panel's own.
func configFile(_ path: String?) -> URL {
    path.map { URL(fileURLWithPath: NSString(string: $0).expandingTildeInPath) } ?? ConfigLoader.defaultFile
}

/// The seats `read`, `record` and `spend` work on: the named file, else the
/// panel's own `seats.json`, else the template's. A file that will not parse
/// is an error, not skipped, since a login it declares would silently go unread.
func readSeats(_ path: String?) throws -> [Seat] {
    let file = configFile(path)
    guard path != nil || FileManager.default.fileExists(atPath: file.path) else { return templateSeats }
    return try ConfigLoader(file: file).load().seats
}

/// A seat's fetcher, with its CLI found wherever the user's login shell would.
@Sendable func liveFetcher(_ seat: Seat) -> any SeatFetching {
    seatFetcher(for: seat, runner: RealProcessRunner(searchPath: .loginShell))
}

/// Each seat's plan beside its name, from its own login first. A seat
/// with none says so, and is never called free.
func read(_ path: String?) async throws {
    try AppPaths.makePrimer()
    let started = Date()
    for seat in try readSeats(path) {
        let outcome = await liveFetcher(seat).fetch(seat, now: Date(), last: nil)
        let now = Date()
        let shown = view(seat, outcome.state, now: now)
        print(PlanText.column(seat.id.rawValue, width: 8)
              + PlanText.column(shown.plan ?? "no plan", width: 10) + " "
              + "\(shown.describe(now: now))"
              + "  (\(String(format: "%.1f", now.timeIntervalSince(started))) s)")
    }
}

func record(_ name: String, from path: String?) async throws {
    let seats = try readSeats(path)
    guard let seat = seats.first(where: { $0.id.rawValue == name }) else {
        throw ProcessFailure("no seat named \(name). Seats: "
                             + seats.map(\.id.rawValue).joined(separator: ", "))
    }
    try AppPaths.makePrimer()
    let outcome = await liveFetcher(seat).fetch(seat, now: Date(), last: nil)
    guard !outcome.lines.isEmpty else {
        throw ProcessFailure("\(name) printed nothing to record: \(view(seat, outcome.state, now: Date()).describe(now: Date()))")
    }
    let directory = FixtureRecording.directory(in: URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
    let file = try FixtureRecording.write(outcome.lines.map(FixtureRecording.redact),
                                          seat: seat.id, date: Date(), into: directory)
    print("recorded \(outcome.lines.count) line(s) to \(file.path)")
}

/// The same loop the panel runs, with the polls printed as well as logged, so
/// a person can read them going by.
func watch() async throws {
    setvbuf(stdout, nil, _IOLBF, 0)   // a poll a person is watching for, piped or not
    let say: @Sendable (String) -> Void = { line in
        let at = Date().formatted(date: .omitted, time: .standard)
        print("\(at)  \(line)")
        PollLog.system(line)
    }
    // No identity observer: the app's is the only one, so `watch` never
    // writes a second observation.
    let poll = Poll(options: Poll.Options(log: say))
    print("watching \(ConfigLoader.defaultFile.path), logged under \(PollLog.subsystem).")
    await poll.run()
}

/// Every listed machine read once, printed in `machines.json`'s shape.
/// The file itself is the app's to write.
func machines(_ path: String?) async throws {
    let file = configFile(path)
    let config = FileManager.default.fileExists(atPath: file.path)
        ? try ConfigLoader(file: file).load() : Config(seats: [], pollMinutes: 5)
    let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("machines-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: scratch) }
    let monitor = MachineMonitor(prober: MachineProber(runner: RealProcessRunner()), file: scratch,
                                 config: { config })
    let states = await monitor.read()
    let printed = MachinesFile(machines: config.machines, states: states, seconds: config.machineSeconds, now: Date())
    print(String(decoding: try printed.data(), as: UTF8.self))
}

/// Another machine onto the LOAD tab: read once over ssh to prove it
/// answers, then added to `seats.json`. Nothing is written when it does not.
func addMachine(_ arguments: ArraySlice<String>) async throws {
    guard let destination = arguments.first else {
        throw ProcessFailure("usage: seatgauge-cli machines add <ssh destination> [label], such as: machines add studio.local Studio")
    }
    let label = arguments.dropFirst().joined(separator: " ")
    let named = label.isEmpty ? String(destination.split(separator: "@").last ?? "").split(separator: ".").first.map(String.init) ?? destination : label
    let machine = Machine(id: MachineList.id(from: named), label: named, ssh: destination)
    let file = ConfigLoader.defaultFile
    guard let text = try? String(contentsOf: file, encoding: .utf8) else {
        throw ProcessFailure("no seats.json at \(file.path) yet; open Seat Gauge once first.")
    }
    _ = try ConfigLoader.decode(Data("{ \"seats\": [], \"machines\": [\(MachineList.entry(machine))] }".utf8))
    print("reading \(destination) over ssh…")
    switch await MachineProber(runner: RealProcessRunner()).read(machine) {
    case let .failure(failure):
        throw ProcessFailure("""
            \(destination) did not answer: \(failure.reason). Nothing was added.
            On that Mac, turn on System Settings > General > Sharing > Remote Login. Then, on this one,
            run `ssh-copy-id \(destination)` so it signs in with a key, and check `ssh \(destination) true`
            returns with no password prompt before trying again.
            """)
    case let .success(reading):
        let hostName = Host.current().localizedName ?? "This Mac"
        let here = Machine(id: MachineList.id(from: hostName), label: hostName)
        let edited = try MachineList.adding(machine, here: here, to: text)
        try PrivateFile.write(Data(edited.utf8), to: file)
        print("added \(machine.label) (\(machine.id)): CPU \(reading.cpuUsed)%, memory \(reading.ramUsed)%, "
              + "\(Int((Double(reading.diskFreeBytes) / 1e9).rounded())) GB disk left, "
              + (reading.agents.map { "\($0.working) agent(s) working" } ?? "no herdr")
              + ". The LOAD tab shows it within a minute.")
    }
}

/// One named transcript's distinct responses, the figure to check the dedupe
/// against `jq ... | sort -u | wc -l`.
func spend(file path: String) {
    let file = URL(fileURLWithPath: path)
    let reading = ClaudeCollector.read(file: file, primer: AppPaths.primer)
    print("\(reading.responses.count) distinct response(s) in \(file.lastPathComponent)"
          + (reading.skipped > 0 ? ", \(reading.skipped) line(s) skipped" : ""))
}

/// One roll-up over `~/.claude` and the configured seats' profiles and
/// Codex's session logs, into the files the app uses, timed.
func spend() async throws {
    let profiles = SpendProfile.from(seats: try readSeats(nil))
    guard !profiles.isEmpty else {
        throw ProcessFailure("no projects folder in ~/.claude or in any seat's profile to walk.")
    }
    let rates = RateCard.load(RateCard.defaultFile) { print($0) }
    guard let run = try await SpendCoordinator(log: { print($0) })
        .run(profiles: profiles, rates: rates, now: Date()) else { return }
    print("profiles: " + profiles.map(\.seat).joined(separator: ", "))
    print("responses: \(run.responses) from \(run.files) file(s), \(run.skipped) line(s) skipped")
    print("rows: \(run.rows.count) in \(SpendCSV.defaultFile.path)")
    // Priced again on today's card, as the panel does: a sealed row keeps the
    // blank it was written with after its model has a price.
    let priced = run.rows.compactMap { Measure.usd.amount(of: $0, rates: rates) }.reduce(Decimal(0), +)
    let unpriced = run.rows.filter { rates.priceStatus(for: $0.model) == .unpriced }
    let names = Set(unpriced.map(\.model)).sorted().joined(separator: ", ")
    print("value: $\(priced.roundedToCents) at list price, \(unpriced.reduce(0) { $0 + $1.responses }) response(s) unpriced"
          + (names.isEmpty ? "" : ": \(names)"))
    print("took: \(run.took.formattedSeconds) s")
    // Read back the way the panel reads it, from the config's `spendFrom`,
    // so the figures here are the Spend tab's All.
    let file = ConfigLoader.defaultFile
    let start = FileManager.default.fileExists(atPath: file.path) ? try ConfigLoader(file: file).load().spendFrom : nil
    let view = SpendView.read(rates: rates, start: start)
    func total(_ measure: Measure) -> String {
        let line = view.chart(measure: measure, now: Date()).whole?.series.first(where: \.isTotal)
        return measure.figure(line?.points.map(\.amount).reduce(0, +) ?? 0)
    }
    print("read back: \(total(.tokens)), \(total(.usd)) on record, as the Spend tab's All draws it")
}

/// One seat signed in through `claude auth login` under its own profile: the
/// link printed, the code read from stdin, and `claude auth status` the proof.
func login(_ arguments: ArraySlice<String>) throws {
    let request = try SeatLogin.Request(arguments: Array(arguments))
    // The code is not echoed, and the terminal is put back however this ends.
    let entry = try HiddenEntry.forCode()
    defer { entry?.end() }
    let signed = try SeatLogin.signIn(request.seat, email: request.email, seats: try readSeats(request.seatsFile),
                                      searchPath: .loginShell,
                                      code: {
                                          entry?.hide()
                                          print("code> ", terminator: "")
                                          fflush(stdout)
                                          let code = readLine()
                                          entry?.restore()
                                          // Neither an unechoed Return nor a pipe's code ends the line.
                                          print("")
                                          fflush(stdout)
                                          return code
                                      },
                                      link: { link in
                                          // Off before anything invites the paste.
                                          entry?.hide()
                                          print("Open this link, sign in to the account for \(request.seat), and paste the code it shows:")
                                          print(link)
                                          fflush(stdout)
                                      })
    print(signed.sentence(request.seat))
}

let usage = "usage: seatgauge-cli --version | log | log-probe | read [seats.json] | machines [seats.json] | machines add <ssh destination> [label] | record <seat> [seats.json] | watch | spend [file] | state [range <r>] [measure <m>] | attribute --seed <file> | import-codex | login <seat> [--email <address>] [seats.json]"
let arguments = Array(CommandLine.arguments.dropFirst())
do {
    switch arguments.first {
    case "log-probe":
        let options = SessionProbe.arguments(Array(arguments.dropFirst()))
        let directory = options.directory ?? AppPaths.support.appendingPathComponent("log-private")
        let config = ConfigLoader(file: directory.deletingLastPathComponent().appendingPathComponent("seats.json"))
        let seats = (try? config.load().seats) ?? []
        let log = try await SessionProbe(directory: directory, profiles: SpendProfile.from(seats: seats), keep: options.keep)
            .run(rates: RateCard.load())
        print(String(decoding: try SessionLogFile.encoder().encode(log), as: UTF8.self))
    case "log":
        let watcher = ConfigWatcher()
        let log = await SessionLogMonitor(prober: MachineProber(runner: RealProcessRunner()),
                                         config: { await watcher.config }).read()
        print(String(decoding: try SessionLogFile.encoder().encode(log), as: UTF8.self))
    case "--version": print("seatgauge-cli \(SeatGaugeVersion.current)")
    case "read": try await read(arguments.dropFirst().first)
    case "record": try await record(arguments.dropFirst().first ?? "", from: arguments.dropFirst(2).first)
    case "watch": try await watch()
    case "spend":
        if let path = arguments.dropFirst().first { spend(file: path) } else { try await spend() }
    case "state": try state(arguments.dropFirst())
    case "attribute": await attribute(arguments.dropFirst())
    case "import-codex": try await importCodex()
    case "login": try login(arguments.dropFirst())
    case "machines":
        if arguments.dropFirst().first == "add" { try await addMachine(arguments.dropFirst(2)) }
        else { try await machines(arguments.dropFirst().first) }
    // No command, or a plain ask for help, is not a mistake: usage on stdout, exit 0.
    case nil, "--help", "-h": print(usage)
    // Anything else is one, so a script sees it: usage on stderr, exit 2.
    default:
        FileHandle.standardError.write(Data("seatgauge-cli: unknown command \(arguments[0])\n\(usage)\n".utf8))
        exit(2)
    }
} catch {
    FileHandle.standardError.write(Data("seatgauge-cli: \(error)\n".utf8))
    exit(1)
}
