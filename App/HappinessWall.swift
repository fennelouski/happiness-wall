import SwiftUI

@main
struct HappinessWallApp: App {
    @State private var store = WallStore()
    var body: some Scene {
        #if os(visionOS)
        mainWindow.defaultSize(width: 1100, height: 740)
        ImmersiveSpace(id: "wall-space") {
            SpatialWall(store: store)
        }
        .immersionStyle(selection: .constant(.mixed), in: .mixed)
        #else
        mainWindow
        #endif
    }

    private var mainWindow: some Scene {
        WindowGroup {
            Group {
                #if os(watchOS)
                Composer(store: store, onClose: nil)
                #else
                Wall(store: store)
                #endif
            }
            .task(id: store.cloudEnabled) { await store.runCloudLoop() }
            .onAppear { store.refreshWidget() }
        }
    }
}

private let inkColor = Color(red: 0.15, green: 0.115, blue: 0.09)
private let wallColor = Color(red: 0.25, green: 0.19, blue: 0.15)
private let ivory = Color(red: 0.99, green: 0.93, blue: 0.82)

extension Paper {
    var color: Color {
        switch self {
        case .pink: Color(red: 0.97, green: 0.69, blue: 0.64)
        case .yellow: Color(red: 0.99, green: 0.84, blue: 0.48)
        case .blue: Color(red: 0.64, green: 0.80, blue: 0.92)
        case .green: Color(red: 0.76, green: 0.85, blue: 0.64)
        case .lavender: Color(red: 0.85, green: 0.76, blue: 0.91)
        }
    }
    var label: LocalizedStringKey {
        switch self { case .pink: "Pink"; case .yellow: "Yellow"; case .blue: "Blue"; case .green: "Green"; case .lavender: "Lavender" }
    }
}
extension Ink {
    var label: LocalizedStringKey {
        switch self { case .ink: "Ink"; case .pencil: "Pencil"; case .marker: "Marker" }
    }
    var face: Font {
        switch self {
        case .ink:
            #if os(watchOS)
            .system(size: 22, design: .serif).italic()
            #else
            .custom("Noteworthy-Bold", size: 26, relativeTo: .title3)
            #endif
        case .pencil: .system(.title3, design: .monospaced)
        case .marker: .system(.title2, design: .rounded).weight(.heavy)
        }
    }
}

struct PaperButton: View {
    var label: LocalizedStringKey
    var selected = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(.subheadline, design: .monospaced, weight: .medium))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .frame(minHeight: 44)
                .foregroundStyle(selected ? inkColor : ivory)
                .background(selected ? ivory : .clear, in: RoundedRectangle(cornerRadius: 4))
                .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(ivory.opacity(0.32)) }
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct Composer: View {
    let store: WallStore
    let onClose: (() -> Void)?
    @State private var draft = WallNote(text: "")
    @State private var failed = false
    @State private var confirmingCloud = false
    @FocusState private var writing: Bool
    #if !os(watchOS)
    @State private var showEvents = false
    @State private var events: [WallEventCandidate] = []
    @State private var location = WallLocation()
    @State private var dictation = WallDictation()
    @Environment(\.scenePhase) private var scenePhase
    @State private var status: LocalizedStringKey?
    @State private var busy = false
    @State private var suggestion: String?
    @State private var suggestionSource: String?
    #endif
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("New note").font(.system(.title, design: .serif, weight: .bold)).foregroundStyle(ivory)
                #if os(watchOS)
                TextField("Write something good…", text: $draft.text)
                if !store.isDemo {
                    cloudButton(store: store, confirming: $confirmingCloud)
                }
                #else
                TextField("Write something good…", text: $draft.text, axis: .vertical)
                    .lineLimit(5...12).textFieldStyle(.plain).focused($writing)
                    .font(draft.ink.face).foregroundStyle(inkColor).padding(20)
                    .background(draft.paper.color, in: RoundedRectangle(cornerRadius: 3))
                TextField("Place (optional)", text: $draft.place).textFieldStyle(.plain).padding(12)
                    .foregroundStyle(ivory)
                    .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(ivory.opacity(0.35)) }
                if !draft.event.isEmpty {
                    Label(draft.event, systemImage: "calendar").foregroundStyle(ivory)
                }
                if !ProcessInfo.processInfo.arguments.contains("--demo-wall") {
                    services
                }
                Swatches(selection: Binding(get: { draft.paper }, set: { draft.paper = $0 ?? .yellow }), allowsAll: false)
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(Ink.allCases) { choice in
                            PaperButton(label: choice.label, selected: draft.ink == choice) { draft.ink = choice }
                        }
                    }
                }.scrollIndicators(.hidden)
                #endif
                HStack {
                    if let onClose { PaperButton(label: "Cancel", action: onClose) }
                    PaperButton(label: "Save", selected: true) {
                        draft.text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !draft.text.isEmpty else { return }
                        if store.save(draft) {
                            draft = WallNote(text: "")
                            onClose?()
                        } else { failed = true }
                    }.disabled(draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if failed { Text("Could not save note.").foregroundStyle(.red) }
            }.padding(20)
        }.frame(maxWidth: 540).background(wallColor)
        #if !os(watchOS)
        .onDisappear { dictation.cancel() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { dictation.cancel() }
        }
        #endif
    }

    #if !os(watchOS)
    private var services: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    PaperButton(label: dictation.isRecording ? "Stop dictation" : "Dictate", selected: dictation.isRecording) {
                        if dictation.isRecording { dictation.stop() }
                        else { perform { try await dictation.start() } }
                    }.disabled(dictation.isFinishing)
                    PaperButton(label: "Pick an event") {
                        perform {
                            events = try await WallCalendar.recent()
                            if events.isEmpty { status = "No recent events" }
                            else { showEvents = true }
                        }
                    }
                    PaperButton(label: "Use my location") {
                        perform {
                            let place = try await location.capture()
                            if draft.place.isEmpty { draft.place = place.label }
                        }
                    }
                    PaperButton(label: "Polish writing") {
                        let original = draft.text
                        guard !original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                        perform {
                            if let edit = try await WallPolish.suggest(original), draft.text == original {
                                suggestionSource = original
                                suggestion = edit
                            } else { status = "No suggestion" }
                        }
                    }
                }.disabled(busy)
            }.scrollIndicators(.hidden)
            if !dictation.transcript.isEmpty {
                Text(dictation.transcript).foregroundStyle(inkColor).padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading).background(draft.paper.color)
                if !dictation.isRecording && !dictation.isFinishing {
                    HStack {
                        PaperButton(label: "Cancel") { dictation.cancel() }
                        PaperButton(label: "Use suggestion", selected: true) {
                            let preceding = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
                            draft.text = preceding.isEmpty ? dictation.transcript : preceding + " " + dictation.transcript
                            dictation.cancel()
                        }
                    }
                }
            }
            if dictation.error != nil { Text("This feature is unavailable.").foregroundStyle(ivory) }
            if let suggestion, suggestionSource == draft.text {
                Text(suggestion).foregroundStyle(inkColor).padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading).background(draft.paper.color)
                HStack {
                    PaperButton(label: "Keep original") { self.suggestion = nil }
                    PaperButton(label: "Use suggestion", selected: true) {
                        draft.text = suggestion
                        self.suggestion = nil
                    }
                }
            }
            if let status { Text(status).font(.footnote).foregroundStyle(ivory) }
        }
        .sheet(isPresented: $showEvents) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    PaperButton(label: "Close") { showEvents = false }
                    ForEach(events) { event in
                        Button {
                            draft.event = event.title
                            draft.day = event.start
                            showEvents = false
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(event.title).font(.system(.headline, design: .serif))
                                Text(event.start, format: .dateTime.month().day().hour().minute()).font(.caption)
                            }.foregroundStyle(inkColor).padding(12).frame(maxWidth: .infinity, alignment: .leading)
                                .background(Paper.yellow.color, in: RoundedRectangle(cornerRadius: 3))
                        }.buttonStyle(.plain)
                    }
                }.padding(20)
            }.frame(minWidth: 320, minHeight: 300).background(wallColor)
        }
    }
    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        status = nil
        Task { @MainActor in
            defer { busy = false }
            do { try await action() }
            catch { status = "This feature is unavailable." }
        }
    }
    #endif
}

@MainActor
private func cloudButton(store: WallStore, confirming: Binding<Bool>) -> some View {
    HStack(spacing: 6) {
        PaperButton(label: store.cloudEnabled ? "Turn off iCloud" : "Turn on iCloud", selected: store.cloudEnabled) {
            if store.cloudEnabled { store.setCloudEnabled(false) }
            else { confirming.wrappedValue = true }
        }
        if store.cloudFailed {
            Image(systemName: "icloud.slash").foregroundStyle(ivory).accessibilityLabel("iCloud is unavailable.")
        }
    }
    .alert("Turn on iCloud?", isPresented: confirming) {
        Button("Cancel", role: .cancel) {}
        Button("Turn on iCloud") { store.setCloudEnabled(true) }
    } message: {
        Text("Save and sync your notes in your private iCloud account.")
    }
}

struct Swatches: View {
    @Binding var selection: Paper?
    var allowsAll = true
    var body: some View {
        HStack(spacing: 2) {
            if allowsAll {
                Button { selection = nil } label: {
                    Image(systemName: "circle.lefthalf.filled")
                        .font(.title3).foregroundStyle(ivory)
                        .frame(width: 44, height: 44)
                        .overlay { Circle().strokeBorder(ivory.opacity(selection == nil ? 1 : 0)).padding(6) }
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("All colors")
                    .accessibilityAddTraits(selection == nil ? .isSelected : [])
            }
            ForEach(Paper.allCases) { paper in
                Button { selection = paper } label: {
                    Circle().fill(paper.color).frame(width: 21, height: 21)
                        .overlay { if selection == paper { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(inkColor) } }
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(Text(paper.label))
                    .accessibilityAddTraits(selection == paper ? .isSelected : [])
            }
        }
    }
}

struct Wall: View {
    private enum Mode: CaseIterable { case wall, calendar, explore
        var label: LocalizedStringKey {
            switch self { case .wall: "Wall"; case .calendar: "Calendar"; case .explore: "Explore" }
        }
    }
    let store: WallStore
    @State private var mode = Mode.wall
    @State private var query = ""
    @State private var selection: Paper? = nil
    @State private var composing = false
    @State private var open: WallNote?
    @State private var tourBack = false
    @State private var confirmingCloud = false
    @State private var month = Date.now
    @State private var day: Date?
    @State private var cursor = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(visionOS)
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    @State private var spatial = false
    @State private var spatialTransition = false
    #endif
    private var filtered: [WallNote] {
        store.notes.filter { $0.matches(query, paper: selection) }.sorted { $0.day > $1.day }
    }
    var body: some View {
        GeometryReader { geo in
            ZStack {
                Cork().ignoresSafeArea()
                VStack(alignment: .leading, spacing: 14) {
                    if mode != .explore {
                        HStack {
                            Text("Happiness Wall").font(.system(.largeTitle, design: .serif, weight: .black)).accessibilityAddTraits(.isHeader)
                            Spacer(minLength: 10)
                            PaperButton(label: "New note", selected: true) { composing = true }
                        }
                    }
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(Mode.allCases, id: \.self) { item in
                                PaperButton(label: item.label, selected: mode == item) {
                                    mode = item
                                    if item == .calendar {
                                        day = nil
                                        if let newest = filtered.first { month = newest.day }
                                    }
                                }
                            }
                            if !store.isDemo {
                                cloudButton(store: store, confirming: $confirmingCloud)
                            }
                            #if os(visionOS)
                            PaperButton(label: spatial ? "Close spatial wall" : "Open spatial wall") {
                                Task { await toggleSpatial() }
                            }
                            .disabled(spatialTransition)
                            #endif
                        }
                    }.scrollIndicators(.hidden)
                    if mode != .explore { filters(compact: geo.size.width < 660) }
                    content(width: geo.size.width, notes: filtered)
                }.foregroundStyle(ivory).padding(20)
                if let open {
                    ZStack {
                        Color.black.opacity(0.68).ignoresSafeArea().accessibilityHidden(true)
                        VStack(alignment: .trailing, spacing: 14) {
                            PaperButton(label: "Close") { self.open = nil }
                            FlippableNote(note: open, requestedBack: tourBack)
                                .frame(maxWidth: 440)
                        }.padding(24)
                    }.zIndex(2).transition(.opacity)
                }
            }.animation(reduceMotion ? nil : .easeInOut(duration: 0.23), value: open)
        }
        #if os(visionOS) && targetEnvironment(simulator)
        .task { await runSimulatorTour() }
        #endif
        .sheet(isPresented: $composing) {
            Composer(store: store) { composing = false }
                .presentationBackground(wallColor)
        }
    }

    #if os(visionOS)
    @MainActor private func toggleSpatial() async {
        guard !spatialTransition else { return }
        spatialTransition = true
        defer { spatialTransition = false }
        if spatial {
            await dismissImmersiveSpace()
            spatial = false
        } else if case .opened = await openImmersiveSpace(id: "wall-space") {
            spatial = true
        }
    }
    #endif

    #if os(visionOS) && targetEnvironment(simulator)
    // Optional simulator walkthrough for actual screen capture; no tab, permission or data changes.
    @MainActor private func runSimulatorTour() async {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("--tour-wall"), args.contains("--demo-wall"), let first = filtered.first else { return }
        do {
            try await Task.sleep(for: .seconds(3))
            open = first
            try await Task.sleep(for: .seconds(2))
            tourBack = true
            try await Task.sleep(for: .seconds(3))
            open = nil
            tourBack = false
            month = first.day
            mode = .calendar
            try await Task.sleep(for: .seconds(3))
            mode = .wall
            query = "garden"
            try await Task.sleep(for: .seconds(3))
            query = ""
            mode = .explore
            cursor = 7
            try await Task.sleep(for: .seconds(3))
            await toggleSpatial()
        } catch {
            return
        }
    }
    #endif

    @ViewBuilder private func filters(compact: Bool) -> some View {
        if compact { VStack(alignment: .leading, spacing: 4) { field; Swatches(selection: $selection) } }
        else { HStack(spacing: 16) { field; Swatches(selection: $selection) } }
    }
    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").accessibilityHidden(true)
            TextField("Search the wall", text: $query, prompt: Text("Search the wall").foregroundStyle(ivory.opacity(0.7)))
                .textFieldStyle(.plain)
        }.padding(.horizontal, 12).frame(minHeight: 44)
            .background(.black.opacity(0.20), in: RoundedRectangle(cornerRadius: 3))
    }

    @ViewBuilder private func content(width: CGFloat, notes: [WallNote]) -> some View {
        if notes.isEmpty {
            Text("No notes yet").font(.system(.title3, design: .serif))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            switch mode {
            case .wall:
                ScrollView { grid(notes: notes, width: width) }.scrollIndicators(.hidden)
            case .calendar:
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        MemoryCalendar(month: $month, day: $day, notes: notes)
                        grid(notes: notes.filter { note in
                            if let day { return Calendar.current.isDate(note.day, inSameDayAs: day) }
                            return Calendar.current.isDate(note.day, equalTo: month, toGranularity: .month)
                        }, width: width)
                    }
                }.scrollIndicators(.hidden)
            case .explore:
                let i = min(cursor, notes.count - 1)
                VStack(spacing: 14) {
                    Spacer(minLength: 0)
                    FlippableNote(note: notes[i]).id(notes[i].id).frame(maxWidth: 400)
                    Spacer(minLength: 0)
                    HStack(spacing: 32) {
                        icon("arrow.left", label: "Previous note") { cursor = max(0, i - 1) }.disabled(i == 0)
                        Text(verbatim: "\(i + 1) / \(notes.count)").font(.system(.footnote, design: .monospaced))
                        icon("arrow.right", label: "Next note") { cursor = min(notes.count - 1, i + 1) }.disabled(i == notes.count - 1)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
    private func grid(notes: [WallNote], width: CGFloat) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: width < 450 ? 138 : 175), spacing: 16)], spacing: 20) {
            ForEach(notes) { note in
                Button { open = note } label: {
                    StickyPaper(note: note, reverse: false)
                        .rotationEffect(.degrees(Self.angle(note.id)))
                }.buttonStyle(.plain)
                    .accessibilityLabel(Text(note.text))
                    .accessibilityHint("Details")
            }
        }.padding(6)
    }
    private static func angle(_ id: UUID) -> Double { Double(Int(id.uuid.15) % 9 - 4) * 0.46 }
}

struct Cork: View {
    var body: some View {
        Canvas { context, size in
            let dx = 13.0
            let columns = max(1, Int(size.width / dx))
            let rows = max(1, Int(size.height / dx))
            for row in 0...rows {
                for col in 0...columns {
                    let k = (row * 229 + col * 147 + row * col * 17) % 113
                    let p = Double(k % 6)
                    let r = CGRect(x: Double(col) * dx + p, y: Double(row) * dx + p / 2,
                                   width: 2 + Double(k % 5), height: 1 + Double(k % 3))
                    context.fill(Path(ellipseIn: r), with: .color(k.isMultiple(of: 3) ? .black.opacity(0.18) : ivory.opacity(0.08)))
                }
            }
        }.background {
            LinearGradient(colors: [wallColor, wallColor.mix(with: .black, by: 0.48)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }.accessibilityHidden(true)
    }
}

private func icon(_ symbol: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Image(systemName: symbol).frame(width: 44, height: 44)
            .overlay { Circle().strokeBorder(ivory.opacity(0.38)).padding(4) }.contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityLabel(Text(label))
}

struct StickyPaper: View {
    let note: WallNote
    let reverse: Bool
    private var curlHeight: CGFloat {
        let days = max(0, Calendar.current.dateComponents([.day], from: note.day, to: .now).day ?? 0)
        return 3 + 12 * min(1, CGFloat(days) / 300)
    }
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                let w = geo.size.width, h = geo.size.height
                let shape = Path { p in
                    p.move(to: .zero)
                    p.addLine(to: CGPoint(x: w, y: 0))
                    p.addLine(to: CGPoint(x: w, y: h - curlHeight))
                    p.addQuadCurve(to: CGPoint(x: w * 0.67, y: h), control: CGPoint(x: w * 0.86, y: h - 2))
                    p.addLine(to: CGPoint(x: 1, y: h))
                    p.closeSubpath()
                }
                shape.fill(note.paper.color)
                    .shadow(color: .black.opacity(0.33), radius: 7, x: 2, y: 7)
                shape.fill(LinearGradient(colors: [.black.opacity(0.14), .clear, .white.opacity(0.15)], startPoint: .top, endPoint: .bottomTrailing))
                Path { p in
                    p.move(to: CGPoint(x: w * 0.65, y: h))
                    p.addQuadCurve(to: CGPoint(x: w, y: h - curlHeight), control: CGPoint(x: w * 0.89, y: h - 1))
                    p.addQuadCurve(to: CGPoint(x: w * 0.65, y: h), control: CGPoint(x: w * 0.83, y: h - curlHeight - 9))
                }.fill(LinearGradient(colors: [.clear, .black.opacity(0.18)], startPoint: .leading, endPoint: .trailing))
                VStack(alignment: .leading, spacing: 10) {
                    if reverse {
                        Text("Details").font(.system(.caption, design: .monospaced, weight: .semibold))
                        Text(note.day, format: .dateTime.weekday(.wide).month(.wide).day().year())
                            .font(.system(.title3, design: .serif, weight: .bold))
                        if !note.place.isEmpty {
                            Label(note.place, systemImage: "mappin.circle").font(.subheadline)
                        }
                        if !note.event.isEmpty {
                            Label(note.event, systemImage: "calendar").font(.subheadline)
                        }
                    } else {
                        Text(note.text).font(note.ink.face).minimumScaleFactor(0.65)
                            .foregroundStyle(inkColor.opacity(note.ink == .pencil ? 0.72 : 1))
                            .frame(maxHeight: .infinity, alignment: .center)
                        Text(note.day, format: .dateTime.month(.abbreviated).day())
                            .font(.system(.caption, design: .monospaced)).foregroundStyle(inkColor.opacity(0.75))
                    }
                }.foregroundStyle(inkColor)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(w > 270 ? 25 : 14)
            }
        }.aspectRatio(1.04, contentMode: .fit)
    }
}

struct FlippableNote: View {
    let note: WallNote
    var requestedBack = false
    @State private var angle: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Button {
            turn(toBack: angle == 0)
        } label: {
            PaperTurn(note: note, angle: angle).aspectRatio(1.04, contentMode: .fit)
        }.buttonStyle(.plain)
            .accessibilityHint(Text(angle == 0 ? LocalizedStringKey("Flip note") : LocalizedStringKey("Back to note")))
            .onChange(of: requestedBack) { _, back in turn(toBack: back) }
    }
    private func turn(toBack: Bool) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.50)) { angle = toBack ? 180 : 0 }
    }
}

private struct PaperTurn: View, Animatable {
    let note: WallNote
    var angle: Double
    var animatableData: Double { get { angle } set { angle = newValue } }
    var body: some View {
        let reverse = angle >= 90
        StickyPaper(note: note, reverse: reverse)
            .rotation3DEffect(.degrees(angle - (reverse ? 180 : 0)), axis: (0, 1, 0), perspective: 0.6)
    }
}

struct MemoryCalendar: View {
    @Binding var month: Date
    @Binding var day: Date?
    let notes: [WallNote]
    private let calendar = Calendar.current
    var body: some View {
        let first = calendar.dateInterval(of: .month, for: month)?.start ?? month
        let length = calendar.range(of: .day, in: .month, for: month)?.count ?? 28
        let padding = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        let counts = Dictionary(grouping: notes, by: { calendar.startOfDay(for: $0.day) })
        let weekdaySymbols = calendar.veryShortStandaloneWeekdaySymbols
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(month, format: .dateTime.month(.wide).year()).font(.system(.title2, design: .serif, weight: .bold))
                Spacer()
                icon("chevron.left", label: "Previous month") { move(-1) }
                icon("chevron.right", label: "Next month") { move(1) }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                ForEach(0..<7) { index in
                    Text(weekdaySymbols[(index + calendar.firstWeekday - 1) % 7]).font(.system(.caption, design: .monospaced))
                }
                ForEach(0..<(padding + length), id: \.self) { index in
                    if index < padding { Color.clear.frame(height: 44).accessibilityHidden(true) }
                    else if let date = calendar.date(byAdding: .day, value: index - padding, to: first) {
                        let present = counts[calendar.startOfDay(for: date)] ?? []
                        let selected = day.map { calendar.isDate(date, inSameDayAs: $0) } ?? false
                        Button { day = selected ? nil : date } label: {
                            VStack(spacing: 3) {
                                Text(calendar.component(.day, from: date), format: .number).font(.system(.subheadline, design: .monospaced))
                                Circle().fill(present.first?.paper.color ?? .clear).frame(width: 5, height: 5)
                            }.frame(maxWidth: .infinity, minHeight: 44)
                                .background(.black.opacity(selected ? 0.35 : 0.11), in: RoundedRectangle(cornerRadius: 3))
                                .overlay { if selected { RoundedRectangle(cornerRadius: 3).strokeBorder(ivory) } }
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .accessibilityLabel(Text(date, format: .dateTime.weekday(.wide).month(.wide).day()))
                            .accessibilityValue(Text("\(present.count) notes"))
                            .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
        }
    }
    private func move(_ offset: Int) {
        if let next = calendar.date(byAdding: .month, value: offset, to: calendar.dateInterval(of: .month, for: month)?.start ?? month) {
            month = next
            day = nil
        }
    }
}

#if os(visionOS)
struct SpatialWall: View {
    let store: WallStore
    var body: some View {
        PhysicalWallCanvas {
            VStack(alignment: .leading, spacing: 12) {
                Text("Happiness Wall").font(.system(.largeTitle, design: .serif, weight: .black)).foregroundStyle(ivory)
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 13), count: 5), spacing: 13) {
                        ForEach(store.notes.sorted { $0.day > $1.day }) { note in FlippableNote(note: note) }
                    }.padding(4)
                }.scrollIndicators(.hidden)
            }.padding(24).frame(width: 1040, height: 660).background { Cork() }.clipShape(.rect(cornerRadius: 8))
        }
    }
}
#endif
