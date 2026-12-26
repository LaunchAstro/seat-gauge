import SeatGaugeCore
import SwiftUI

/// One machine as its LOAD card draws it: a meter each for CPU, memory and
/// disk, the Code Factory parts a hover shows in their place, and the agents,
/// the parts' one light and the room word in the header.
struct MachineCard: Equatable, Identifiable {
    struct Line: Equatable, Identifiable {
        let name: String
        let used: Int
        /// The column a seat card gives its countdown: the load average,
        /// the memory size, the disk space left.
        let detail: String
        var id: String { name }
        var tone: MeterTone { .of(usedPercent: used) }
    }

    /// One part's line: its light, its name, what it says, when it last
    /// worked and the word for the light.
    struct PartLine: Equatable, Identifiable {
        let id: String
        let light: PartLight
        let word: String
        let name: String
        let says: String
        let worked: String
        let help: String
        /// The line as VoiceOver reads it.
        var spoken: String { [name, word, says, worked].filter { !$0.isEmpty }.joined(separator: ", ") }
    }

    /// All the parts' one light, for the header.
    struct PartsMark: Equatable {
        let light: PartLight
        let word: String
    }

    let id: String
    let label: String
    let room: Room?
    let lines: [Line]
    let note: String
    let dimmed: Bool
    var parts: [PartLine] = []
    var partsMark: PartsMark? = nil

    /// CPU and memory are the 30-second averages, with an arrow when they
    /// are rising or falling; LINES has the second-by-second.
    static func make(_ machine: Machine, state: MachineState?, samples: [LoadSample] = [], now: Date) -> MachineCard {
        let reading = state?.reading
        let summary = reading.map { MachineSummary(reading: $0, samples: samples, now: now) }
        let lines = reading.flatMap { reading in summary.map { summary in
            [Line(name: "CPU", used: summary.cpu,
                  detail: arrow(summary.cpuTrend) + "load \(Int((reading.load.first ?? 0).rounded()))/\(reading.cores)"),
             Line(name: "RAM", used: summary.ram,
                  detail: arrow(summary.ramTrend) + "of \(gigabytes(reading.ramBytes, binary: true))"),
             Line(name: "DISK", used: reading.diskUsed, detail: "\(gigabytes(reading.diskFreeBytes)) left")]
        } } ?? []
        let note: String
        switch state {
        case .none:
            note = "reading…"
        case let .live(reading):
            note = agents(reading.agents)
        case let .unreachable(reason, last):
            note = last.map { "unreachable, read \(Countdown.text(until: now, now: $0.takenAt)) ago" } ?? reason
        }
        let live: Bool = if case .live = state { true } else { false }
        let parts = reading?.parts ?? []
        return MachineCard(id: machine.id, label: machine.label, room: live ? summary?.room : nil,
                           lines: lines, note: note, dimmed: state != nil && !live,
                           parts: FactoryPart.sorted(parts, now: now, fresh: live).map { part($0, now: now, fresh: live) },
                           partsMark: FactoryPart.overall(parts, now: now, fresh: live)
                               .map { PartsMark(light: $0.light, word: $0.word.first?.isNumber == true ? $0.word : "parts \($0.word)") })
    }

    static func part(_ part: FactoryPart, now: Date, fresh: Bool) -> PartLine {
        let (light, word) = part.light(now: now, fresh: fresh)
        // The span since, counted as every countdown is.
        let worked = part.lastWorked.map { "\(Countdown.text(until: now, now: $0)) ago" } ?? "no work seen"
        let says = part.problem ?? part.says ?? ""
        let hears = !part.alerts ? nil : part.hears.map { "alerts go to \($0)" } ?? "nobody hears its alerts"
        return PartLine(id: part.id, light: light, word: word, name: part.name, says: says, worked: worked,
                        help: ([part.name, part.project, part.kind.rawValue, says, "last worked: \(worked)", hears] as [String?])
                            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n"))
    }

    static func arrow(_ trend: Trend?) -> String {
        switch trend {
        case .rising: "↑ "
        case .falling: "↓ "
        case .steady, .none: ""
        }
    }

    /// What herdr says the agents are doing. Blocked ones come first, since
    /// they are waiting on a person.
    static func agents(_ count: AgentCount?) -> String {
        guard let count else { return "no herdr agents found" }
        guard count.total > 0 else { return "no agents" }
        return ([count.blocked > 0 ? "\(count.blocked) blocked" : nil,
                 "\(count.working) working", "\(count.idle) idle"] as [String?])
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// Whole gigabytes: memory in the binary ones macOS sells it in, disk in
    /// the decimal ones Finder counts it in.
    static func gigabytes(_ bytes: Int64, binary: Bool = false) -> String {
        "\(Int((Double(bytes) / (binary ? 1_073_741_824 : 1e9)).rounded()))G"
    }
}

extension Room {
    var word: String { rawValue.uppercased() }

    var color: Color {
        switch self {
        case .free: Tone.success
        case .busy: Tone.warning
        case .full: Tone.danger
        }
    }
}

extension PartLight {
    var color: Color {
        switch self {
        case .green: Tone.success
        case .amber: Tone.warning
        case .red: Tone.danger
        case .grey: Tone.inkMuted
        }
    }

    /// A shape of its own for each light, so none rests on colour alone.
    var symbol: String {
        switch self {
        case .green: "circle.fill"
        case .amber: "triangle.fill"
        case .red: "xmark.square.fill"
        case .grey: "circle"
        }
    }
}

/// A light: its shape in its colour.
struct PartMark: View {
    let light: PartLight

    var body: some View {
        let side = CardMetrics.scaled(8)
        Image(systemName: light.symbol).resizable().scaledToFit().frame(width: side, height: side)
            .foregroundStyle(light.color)
            .accessibilityLabel(light.rawValue)
    }
}

/// The parts, one a line, the worst first. It shows as many whole lines as
/// the height holds, spread over it, and scrolls when there are more.
struct PartsList: View {
    let parts: [MachineCard.PartLine]
    let height: CGFloat
    /// How many lines the arrow keys have moved it.
    var steps = 0

    static let lineHeight: CGFloat = 14
    static let gap: CGFloat = 1
    /// Room for the longest common word, `WARNING`.
    static let wordWidth: CGFloat = 46

    /// How many whole lines `height` holds.
    static func lines(in height: CGFloat) -> Int {
        let gap = CardMetrics.scaled(gap)
        return max(1, Int((height + gap) / (CardMetrics.scaled(lineHeight) + gap)))
    }

    var body: some View {
        let line = CardMetrics.scaled(Self.lineHeight), shown = CGFloat(Self.lines(in: height))
        let gap = min(4 * CardMetrics.scaled(Self.gap), max(0, height - shown * line) / max(1, shown - 1))
        WheelScroll(tab: .load, nudge: CGFloat(steps) * (line + gap)) {
            VStack(alignment: .leading, spacing: gap) {
                ForEach(parts) { self.line($0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: shown * line + (shown - 1) * gap)
    }

    private func line(_ part: MachineCard.PartLine) -> some View {
        HStack(spacing: CardMetrics.headerSpacing) {
            PartMark(light: part.light)
            Text(part.name).foregroundStyle(Tone.ink).layoutPriority(1)
            Text(part.says).foregroundStyle(Tone.inkDim)
            Spacer(minLength: CardMetrics.Header.spacer)
            Text(part.worked).foregroundStyle(Tone.inkMuted).fixedSize()
            Text(part.word.uppercased()).foregroundStyle(part.light.color).fixedSize()
                .frame(minWidth: CardMetrics.scaled(Self.wordWidth), alignment: .trailing)
        }
        .font(Type.mono(CardMetrics.Glance.label))
        .lineLimit(1)
        .truncationMode(.tail)
        .frame(height: CardMetrics.scaled(Self.lineHeight))
        .contentShape(Rectangle())
        .help(part.help)
        .accessibilityElement(children: .combine)
    }
}

/// The LOAD tab: one card per machine in `seats.json` order, in the seat
/// cards' boxes, columns and rows.
struct LoadTab: View {
    var mirror = GaugeMirror.shared
    @Environment(\.pinnedCardRows) private var pinned

    var body: some View {
        let cards = mirror.machines.map {
            MachineCard.make($0, state: mirror.machineStates[$0.id], samples: mirror.machineHistory[$0.id] ?? [], now: Date())
        }
        let rows = pinned ?? VerticalFit.rows
        let columns = PanelLayout.columns(cards: cards.count, rows: rows)
        // As the seat cards do: in rows, filling the width while a row fits,
        // and sliding sideways at their minimum when it does not.
        ViewThatFits(in: .horizontal) {
            grid(cards, rows).frame(idealWidth: PanelLayout.minimumContentWidth(cards: columns))
            CardScroller(ids: cards.prefix(columns).map(\.id)) { grid(cards, rows) }
        }
    }

    private func grid(_ cards: [MachineCard], _ rows: Int) -> some View {
        CardGrid(rows: rows) {
            ForEach(cards) { MachineCardView(card: $0, history: mirror.machineHistory[$0.id] ?? []).id($0.id) }
        }
    }
}

/// The header, and under it the bars or the lines. The pointer over a machine
/// with parts, or the keyboard on it, shows them in that same space. The bars
/// are always laid out, so nothing shown over them moves the card.
struct MachineCardView: View {
    let card: MachineCard
    var history: [LoadSample] = []
    @FocusState private var focused: Bool
    /// Whether a key brought the focus here or was pressed on it. With macOS
    /// keyboard navigation on, a window hands its first card the focus as it opens.
    @State private var keyed = false
    @State private var steps = 0
    /// What the bars have, which is what the parts get.
    @State private var room: CGFloat = 0

    private var mirror: GaugeMirror { .shared }
    /// A hidden tab's card still lies under the pointer.
    private var hasParts: Bool { !card.parts.isEmpty && mirror.tab == .load }
    private var showsParts: Bool { hasParts && ((focused && keyed) || mirror.hoveredMachine == card.id) }

    var body: some View {
        let lines = mirror.loadView == .lines
        VStack(alignment: .leading, spacing: CardMetrics.rowSpacing) {
            header
            if !card.lines.isEmpty {
                bars
                    .opacity(showsParts || lines ? 0 : 1)
                    .accessibilityHidden(lines)
                    // All the card has, so a window dragged taller shows more parts.
                    .frame(maxHeight: .infinity, alignment: .top)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room = $0 }
                    .overlay(alignment: .top) {
                        if showsParts {
                            // The header's light reads them out.
                            PartsList(parts: card.parts, height: room, steps: steps).accessibilityHidden(true)
                        } else if lines {
                            graph
                        }
                    }
            }
        }
        .animation(.easeInOut(duration: CardDetailMetrics.fade), value: showsParts)
        .modifier(CardBox())
        .opacity(card.dimmed ? 0.6 : 1)
        .onHover { inside in
            if inside { mirror.hoveredMachine = card.id } else if mirror.hoveredMachine == card.id { mirror.hoveredMachine = nil }
        }
        // As a button takes it: with Tab, when macOS has keyboard navigation on.
        .focusable(hasParts, interactions: .activate)
        .focused($focused)
        .onChange(of: focused) { keyed = focused && NSApp.currentEvent?.type == .keyDown }
        .onKeyPress(.downArrow) { move(1) }
        .onKeyPress(.upArrow) { move(-1) }
        .onKeyPress(.escape) { focused = false; return .handled }
    }

    /// The first press on a card whose list is not up shows it; the next move it.
    private func move(_ step: Int) -> KeyPress.Result {
        if showsParts { steps += step }
        keyed = true
        return .handled
    }

    private var header: some View {
        HStack(spacing: CardMetrics.headerSpacing) {
            Text(card.label.uppercased())
                .font(Type.display(CardMetrics.Header.provider))
                .tracking(CardMetrics.scaled(CardMetrics.Header.providerTracking))
                .foregroundStyle(Tone.ink)
                .lineLimit(1)
                .fixedSize()
            // The agents ride in the header, so the card is as tall as a
            // seat card and the panel keeps no empty strip under them. Over
            // the parts it says how many there are.
            Text(showsParts ? partsNote : card.note)
                .font(Type.mono(CardMetrics.Header.seat))
                .tracking(CardMetrics.scaled(CardMetrics.Header.seatTracking))
                .foregroundStyle(Tone.inkMuted)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: CardMetrics.Header.spacer)
            if let parts = card.partsMark {
                HStack(spacing: CardMetrics.headerSpacing) {
                    PartMark(light: parts.light)
                    Text(parts.word.uppercased()).foregroundStyle(parts.light.color).lineLimit(1)
                }
                // Apart from the room word, which is not about the parts.
                .padding(.trailing, CardMetrics.headerSpacing)
                .layoutPriority(1)
                // VoiceOver steps into the light for every part, with no
                // pointer and no hover.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(card.label) parts, \(parts.light.rawValue): \(parts.word)")
                .accessibilityChildren { ForEach(card.parts) { Text($0.spoken) } }
            }
            if let room = card.room {
                // One line, or a card at its narrowest wraps it and grows.
                Text(room.word).foregroundStyle(room.color).lineLimit(1).fixedSize()
            }
        }
        .font(Type.mono(CardMetrics.Header.pickSize))
        .tracking(CardMetrics.Header.pickTracking)
        .frame(minHeight: SeatMark.side(TextScale.current))
    }

    private var partsNote: String {
        let count = card.parts.count
        return "\(count) part\(count == 1 ? "" : "s")" + (count > PartsList.lines(in: room) ? " · scroll" : "")
    }

    private var bars: some View {
        VStack(alignment: .leading, spacing: CardMetrics.rowSpacing) {
            ForEach(card.lines) { line in
                CardLine {
                    Label(text: line.name, size: CardMetrics.Glance.label)
                        .frame(width: CardMetrics.nameWidth, alignment: .leading)
                    Meter(fill: Double(line.used) / 100, color: line.tone.color)
                    Text(line.detail)
                        .font(Type.mono(CardMetrics.Glance.label)).foregroundStyle(Tone.inkMuted)
                        .fixedSize()
                        .modifier(RowGap())
                        .frame(minWidth: CardMetrics.countdownWidth, alignment: .trailing)
                    Text("\(line.used)%")
                        .font(Type.mono(CardMetrics.Glance.percent)).foregroundStyle(Tone.inkMuted)
                        .tracking(CardMetrics.digitTracking)
                        .fixedSize()
                        .frame(minWidth: CardMetrics.percentWidth, alignment: .trailing)
                }
            }
        }
    }

    /// The chart, with its key down the side in the lines' own colours.
    private var graph: some View {
        HStack(alignment: .top, spacing: CardMetrics.columnSpacing) {
            VStack(alignment: .leading, spacing: CardMetrics.rowSpacing) {
                Text("CPU \(card.lines.first?.used ?? 0)%").foregroundStyle(LoadChart.cpuColor)
                Text("RAM \(card.lines.dropFirst().first?.used ?? 0)%").foregroundStyle(LoadChart.ramColor)
                Text("10 MIN").foregroundStyle(Tone.inkDim)
            }
            .font(Type.mono(CardMetrics.Glance.label))
            .lineLimit(1)
            .fixedSize()
            LoadChart(samples: history, now: Date())
        }
    }
}

/// CPU and memory over the last ten minutes, 0 to 100 percent, newest at
/// the right edge. A gap in the reads draws as a straight line across it.
struct LoadChart: View {
    let samples: [LoadSample]
    let now: Date

    static var cpuColor: Color { Tone.current.accent }
    static var ramColor: Color { Tone.ink }

    var body: some View {
        GeometryReader { space in
            let size = space.size
            ZStack {
                ForEach([25, 50, 75], id: \.self) { line in
                    Path { path in
                        let y = size.height * (1 - Double(line) / 100)
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    .stroke(Tone.meterTrack.opacity(0.6), lineWidth: 1)
                }
                trace(\.ram, in: size).stroke(Self.ramColor, lineWidth: 1)
                trace(\.cpu, in: size).stroke(Self.cpuColor, lineWidth: 1.5)
            }
        }
        .frame(minHeight: 20, maxHeight: .infinity)
        .accessibilityLabel("CPU and memory over the last ten minutes")
    }

    private func trace(_ value: KeyPath<LoadSample, Int>, in size: CGSize) -> Path {
        Path { path in
            for (index, sample) in samples.enumerated() {
                let age = now.timeIntervalSince(sample.at)
                let point = CGPoint(x: size.width * max(0, 1 - age / LoadSample.span),
                                    y: size.height * (1 - Double(sample[keyPath: value]) / 100))
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
        }
    }
}
