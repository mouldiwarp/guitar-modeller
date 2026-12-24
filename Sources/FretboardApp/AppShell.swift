import SwiftUI
import FretboardKit

extension Notification.Name {
    static let selectTab = Notification.Name("FretboardModeller.selectTab")
    /// Moves to the previous (object: -1) or next (object: 1) main workflow step.
    static let stepWorkflow = Notification.Name("FretboardModeller.stepWorkflow")
}

/// The main design workflow: the steps a guitar is designed in, in order. Each step is one or more tabs.
/// To add a step (e.g. a whole-guitar view after the neck), add a case here, give it a tab and a `state`.
enum WorkflowStep: Int, CaseIterable, Identifiable {
    case fretboard = 1, body, neck, guitar

    var id: Int { rawValue }
    var number: Int { rawValue }

    var title: String {
        switch self {
        case .fretboard: "Fretboard"
        case .body: "Body"
        case .neck: "Neck"
        case .guitar: "Guitar"
        }
    }

    /// The tab the step opens on.
    var home: AppTab {
        switch self {
        case .fretboard: .designer
        case .body: .body
        case .neck: .neck
        case .guitar: .guitar
        }
    }

    /// The step's tabs, in tab-bar order. Markers and Toolpath belong to the fretboard step: they change the board
    /// itself (marker pockets, nut slot and fret slots are cut into its model and STL) and make its G-code.
    var tabs: [AppTab] { AppTab.allCases.filter { $0.step == self } }

    var previous: WorkflowStep? { WorkflowStep(rawValue: rawValue - 1) }
    var next: WorkflowStep? { WorkflowStep(rawValue: rawValue + 1) }

    enum State { case todo, done, problem }

    @MainActor func state(store: ModelStore, project: ProjectController, neck: NeckStore) -> State {
        switch self {
        case .fretboard:
            store.errors.isEmpty && store.markerErrors.isEmpty ? .done : .problem
        case .body:
            project.body.shape != nil ? .done : .todo
        case .neck:
            // The neck is only built once its tab has been opened.
            !neck.errors.isEmpty ? .problem : (neck.mesh != nil ? .done : .todo)
        case .guitar:
            // Done when there is something to put together: a body and a built neck.
            project.body.shape != nil && neck.mesh != nil && neck.errors.isEmpty ? .done : .todo
        }
    }

    @MainActor func stateText(_ s: State) -> String {
        switch (self, s) {
        case (_, .done): "Done"
        case (.fretboard, _): "Check inputs"
        case (.body, _): "No body yet"
        case (.neck, .problem): "Check neck"
        case (.neck, _): "Not built yet"
        case (.guitar, _): "Needs body + neck"
        }
    }
}

/// The app's tools. To add a tool, add a case here and fill in its title, icon, shortcut,
/// content, group and (optionally) status; the shell, tab bar and View menu pick it up automatically.
enum AppTab: String, CaseIterable, Identifiable {
    // The tab bar and the View menu show them in this order: the main steps, then the optional tools, then the defaults.
    case designer, markers, toolpath, body, neck, guitar, pocket, template, settings, neckSettings

    var id: String { rawValue }

    /// Where the tab sits in the tab bar.
    enum Group { case main, optional, defaults }

    var group: Group {
        switch self {
        case .designer, .markers, .toolpath, .body, .neck, .guitar: .main
        case .pocket, .template: .optional
        case .settings, .neckSettings: .defaults
        }
    }

    /// The main workflow step the tab belongs to, if any.
    var step: WorkflowStep? {
        switch self {
        case .designer, .markers, .toolpath: .fretboard
        case .body: .body
        case .neck: .neck
        case .guitar: .guitar
        default: nil
        }
    }

    var title: String {
        switch self {
        case .designer: "Fretboard Designer"
        case .neck: "Neck Designer"
        case .guitar: "Guitar"
        case .pocket: "Neck Pocket"
        case .body: "Body Designer"
        case .markers: "Markers"
        case .toolpath: "Toolpath"
        case .template: "Fret Template"
        case .settings: "Fretboard Defaults"
        case .neckSettings: "Neck Defaults"
        }
    }

    /// Shorter name for the main step tabs, used only when the window is too narrow for the full names.
    var shortTitle: String {
        switch self {
        case .designer: "Fretboard"
        case .body: "Body"
        case .neck: "Neck"
        case .guitar: "Guitar"
        default: title
        }
    }

    var subtitle: String {
        switch self {
        case .designer: "Parametric fretboard STL"
        case .neck: "Matching neck STL · beta"
        case .guitar: "The whole guitar · explode into parts"
        case .pocket: "Body pocket G-code · separate job"
        case .body: "Body outline · STL, SVG, DXF"
        case .markers: "Fret dots & 12th fret inlay"
        case .toolpath: "G-code · WorkBee Z1+ or FoxAlien XE-Pro Ultra"
        case .template: "Chop-saw jig · marker-hole G-code"
        case .settings: "Starting values for the fretboard"
        case .neckSettings: "Starting values for the neck"
        }
    }

    var systemImage: String {
        switch self {
        case .designer: "cube.transparent"
        case .neck: "guitars"
        case .guitar: "square.3.layers.3d"
        case .pocket: "square.dashed.inset.filled"
        case .body: "oval.portrait"
        case .markers: "circle.grid.2x1"
        case .toolpath: "scope"
        case .template: "ruler"
        case .settings: "slider.horizontal.3"
        case .neckSettings: "slider.vertical.3"
        }
    }

    /// ⌘1–⌘3 are the main steps; ⌘4 is kept for a fourth main step.
    var shortcut: KeyEquivalent {
        switch self {
        case .designer: "1"
        case .body: "2"
        case .neck: "3"
        case .guitar: "4"
        case .markers: "5"
        case .toolpath: "6"
        case .pocket: "7"
        case .template: "8"
        case .settings: "9"
        case .neckSettings: "0"
        }
    }

    /// Whether the tab can be opened for the current model.
    @MainActor func isEnabled(_ store: ModelStore) -> Bool {
        switch self {
        case .toolpath: store.errors.isEmpty
        default: true
        }
    }

    @ViewBuilder var content: some View {
        switch self {
        case .designer: DesignerView()
        case .neck: NeckView()
        case .guitar: GuitarView()
        case .pocket: PocketView()
        case .body: BodyView()
        case .markers: MarkersView()
        case .toolpath: ToolpathView()
        case .template: FretTemplateView()
        case .settings: SettingsView()
        case .neckSettings: NeckDefaultsView()
        }
    }

    /// Live readouts shown at the right of the step strip while the tab is selected.
    @ViewBuilder var status: some View {
        switch self {
        case .designer: DesignerStatus()
        case .neck: NeckStatus()
        case .pocket: PocketStatus()
        case .body: BodyStatus()
        case .markers: MarkersStatus()
        case .toolpath: ToolpathStatus()
        case .guitar, .template, .settings, .neckSettings: EmptyView()
        }
    }
}

/// The single window: a header with the tab bar, a slim strip with the workflow steps, and the selected tool below.
/// Tabs are created the first time they are opened and then kept, so each keeps its
/// camera, settings and results while you work in another tab.
struct AppShell: View {
    @EnvironmentObject var store: ModelStore
    @EnvironmentObject var project: ProjectController
    @EnvironmentObject var neckStore: NeckStore
    // Observed so the unsaved-changes marker updates when their settings change.
    @EnvironmentObject var toolpathStore: ToolpathStore
    @EnvironmentObject var markerStore: MarkerStore
    @State private var selection: AppTab = AppShell.launchTab
    @State private var opened: Set<AppTab> = [AppShell.launchTab]
    /// The main step last worked in, so an optional tool or the defaults can lead back to it.
    @State private var lastStep: WorkflowStep = AppShell.launchTab.step ?? .fretboard

    /// `--body`, `--neck`, `--guitar`, `--pocket`, `--toolpath`, `--template`, `--settings`, `--neck-defaults` or `--inlay-image <file>`
    /// start on that tab (development aids).
    static var launchTab: AppTab {
        let a = CommandLine.arguments
        return a.contains("--neck-defaults") ? .neckSettings : a.contains("--guitar") ? .guitar : a.contains("--body") ? .body : a.contains("--pocket") ? .pocket : a.contains("--neck") ? .neck : a.contains("--settings") ? .settings : a.contains("--toolpath") ? .toolpath : a.contains("--template") ? .template : (a.contains("--inlay-image") ? .markers : .designer)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            stepStrip
            ZStack {
                ForEach(AppTab.allCases) { tab in
                    if opened.contains(tab) {
                        let active = tab == selection
                        tab.content
                            .opacity(active ? 1 : 0)
                            .allowsHitTesting(active)
                            .accessibilityHidden(!active)
                    }
                }
            }
        }
        .background(Backdrop())
        .background(WindowTint())
        .foregroundStyle(Theme.text)
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        .navigationTitle(project.title + (project.isDirty ? " — Edited" : ""))
        .frame(minWidth: 1500, minHeight: 760)
        .onReceive(NotificationCenter.default.publisher(for: .selectTab)) { n in
            if let tab = n.object as? AppTab { select(tab) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .stepWorkflow)) { n in
            if let d = n.object as? Int { move(d) }
        }
        .onChange(of: store.errors.isEmpty) { valid in
            // Don't strand the user on a tab that needs a valid model.
            if !valid, !selection.isEnabled(store) { select(.designer) }
        }
        // Keep the neck built whichever tab is open, so the step strip, Guitar and Pocket
        // are right from launch. NeckStore skips a rebuild when nothing has changed.
        .onAppear { buildNeck() }
        .onChange(of: project.neck) { _ in buildNeck() }
        .onChange(of: store.meshVersion) { _ in buildNeck() }
        .onChange(of: store.errors) { _ in buildNeck() }
        .onChange(of: store.markers.strings) { _ in buildNeck() }
        .onChange(of: project.body.shape) { _ in buildNeck() }
    }

    private func buildNeck() {
        neckStore.update(board: store.params, boardErrors: store.errors, neck: project.neck,
                         strings: store.markers.strings, body: project.body.shape)
    }

    private func select(_ tab: AppTab) {
        guard tab.isEnabled(store) else { return }
        opened.insert(tab)
        selection = tab
        if let s = tab.step { lastStep = s }
    }

    /// The step being worked in: the selected tab's, or the last one used while in an optional tool or the defaults.
    private var currentStep: WorkflowStep { selection.step ?? lastStep }

    /// Back (-1) or Next (+1). From an optional tool or the defaults, either one returns to the last step.
    private func move(_ d: Int) {
        guard selection.step != nil else { select(lastStep.home); return }
        if let s = WorkflowStep(rawValue: currentStep.rawValue + d) { select(s.home) }
    }

    // MARK: Tab bar

    private func tabButton(_ tab: AppTab, icons: Bool, short: Bool = false) -> some View {
        TabButton(tab: tab, icon: icons, short: short, selected: tab == selection, enabled: tab.isEnabled(store)) { select(tab) }
    }

    private func mainTabs(icons: Bool, short: Bool) -> some View {
        HStack(spacing: 4) {
            ForEach(WorkflowStep.allCases) { step in
                if step != WorkflowStep.allCases.first {
                    Image(systemName: "chevron.compact.right").font(.system(size: 11)).foregroundStyle(Theme.dim.opacity(0.6))
                }
                StepNumber(number: step.number, lit: currentStep == step && selection.step != nil)
                HStack(spacing: 2) {
                    ForEach(step.tabs) { tabButton($0, icons: icons, short: short) }
                }
                // A step with several tabs is boxed so they read as one step.
                .padding(step.tabs.count > 1 ? 2 : 0)
                .overlay {
                    if step.tabs.count > 1 { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.gold.opacity(0.22), lineWidth: 0.75) }
                }
            }
        }
    }

    private func tabs(icons: Bool, short: Bool = false) -> some View {
        HStack(spacing: 4) {
            mainTabs(icons: icons, short: short)
            Rectangle().fill(Theme.gold.opacity(0.35)).frame(width: 1, height: 18).padding(.horizontal, 6)
            Text("OPTIONAL").font(Theme.caption(9.5)).tracking(0.8).foregroundStyle(Theme.dim).fixedSize()
                .help("Tools for more manually designed builds")
            ForEach(AppTab.allCases.filter { $0.group == .optional }) { tabButton($0, icons: icons) }
        }
        .fixedSize()
    }

    private func defaultsTabs(icons: Bool) -> some View {
        HStack(spacing: 4) {
            ForEach(AppTab.allCases.filter { $0.group == .defaults }) { tabButton($0, icons: icons) }
        }
        .fixedSize()
    }

    private var header: some View {
        HStack(spacing: 14) {
            FretboardGlyph().frame(width: 20, height: 16)
            Text(AppIdentity.name.uppercased()).font(Theme.headingBold(15)).tracking(2.5).foregroundStyle(Theme.offwhite)
                .lineLimit(1).fixedSize()
            HStack(spacing: 4) {
                Text(project.title).font(Theme.heading(11.5)).foregroundStyle(Theme.text.opacity(0.85)).lineLimit(1)
                if project.isDirty { LedDot(on: true, color: Theme.amber, size: 6).help("Unsaved changes (⌘S to save)") }
            }
            .frame(maxWidth: 160, alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)
            // In a narrower window the icons go, then the main step tabs use short names (their step number and the
            // step strip still say what they are). Each tab's subtitle is its tooltip, so the tabs never shift when
            // the selection changes.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { tabs(icons: true); Spacer(minLength: 0); defaultsTabs(icons: true) }
                HStack(spacing: 14) { tabs(icons: false); Spacer(minLength: 0); defaultsTabs(icons: false) }
                HStack(spacing: 10) { tabs(icons: false, short: true); Spacer(minLength: 0); defaultsTabs(icons: false) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
        .background(Theme.obsidian.opacity(0.88))
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.gold.opacity(0.4)).frame(height: 1) }
    }

    // MARK: Step strip

    /// The main steps with their done / not-done state, Back and Next, and the selected tab's live readouts.
    private var stepStrip: some View {
        let inStep = selection.step != nil
        let step = currentStep
        return HStack(spacing: 10) {
            if inStep {
                StripButton(title: "BACK", systemImage: "chevron.left", enabled: step.previous != nil,
                            help: step.previous.map { "Back to step \($0.number): \($0.title) (⌘[)" } ?? "") { move(-1) }
            } else {
                StripButton(title: "BACK TO \(lastStep.title.uppercased())", systemImage: "arrow.uturn.left", enabled: true,
                            help: "Return to step \(lastStep.number): \(lastStep.title)") { select(lastStep.home) }
            }
            HStack(spacing: 6) {
                ForEach(WorkflowStep.allCases) { s in
                    if s != WorkflowStep.allCases.first { Rectangle().fill(Theme.gold.opacity(0.25)).frame(width: 18, height: 1) }
                    StepPill(step: s, state: s.state(store: store, project: project, neck: neckStore),
                             current: inStep && s == step) { select(s.home) }
                }
            }
            if inStep {
                StripButton(title: "NEXT", systemImage: "chevron.right", trailingIcon: true, enabled: step.next != nil,
                            help: step.next.map { "Next: step \($0.number), \($0.title) (⌘])" } ?? "") { move(1) }
            }
            Spacer(minLength: 10)
            selection.status.fixedSize()
        }
        .padding(.horizontal, 14)
        .frame(height: 30)
        .background(Theme.obsidian.opacity(0.6))
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.gold.opacity(0.18)).frame(height: 1) }
    }
}

/// The step's number ahead of its tabs in the tab bar.
private struct StepNumber: View {
    let number: Int
    let lit: Bool

    var body: some View {
        Text("\(number)")
            .font(Theme.caption(10.5))
            .foregroundStyle(lit ? Theme.obsidian : Theme.gold)
            .frame(width: 16, height: 16)
            .background(Circle().fill(lit ? Theme.gold : Color.clear))
            .overlay(Circle().strokeBorder(Theme.gold.opacity(lit ? 0.9 : 0.5), lineWidth: 0.75))
            .accessibilityLabel("Step \(number)")
    }
}

/// One main step in the step strip: number, name and an LED for its state. Opens the step.
private struct StepPill: View {
    let step: WorkflowStep
    let state: WorkflowStep.State
    let current: Bool
    let action: () -> Void

    private var color: Color {
        switch state {
        case .done: Theme.ok
        case .problem: Theme.danger
        case .todo: Theme.steel
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                LedDot(on: state != .todo, color: color, size: 6)
                Text("\(step.number)  \(step.title.uppercased())").font(Theme.caption(10.5)).tracking(0.8)
                    .foregroundStyle(current ? Theme.obsidian : Theme.text.opacity(0.85))
                Text(step.stateText(state).uppercased()).font(Theme.caption(9.5)).tracking(0.6)
                    .foregroundStyle(current ? Theme.obsidian.opacity(0.7) : (state == .problem ? Theme.danger : Theme.dim))
            }
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(LampFace(on: current, tint: Theme.accent))
        }
        .buttonStyle(.plain)
        .help("Step \(step.number): \(step.title) · \(step.stateText(state)) (⌘\(String(step.home.shortcut.character)))")
        .accessibilityAddTraits(current ? .isSelected : [])
    }
}

/// Back / Next in the step strip.
private struct StripButton: View {
    let title: String
    let systemImage: String
    var trailingIcon = false
    let enabled: Bool
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if !trailingIcon { Image(systemName: systemImage).font(.system(size: 9, weight: .bold)) }
                Text(title).font(Theme.caption(10.5)).tracking(0.8)
                if trailingIcon { Image(systemName: systemImage).font(.system(size: 9, weight: .bold)) }
            }
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 9)
            .frame(height: 20)
            .foregroundStyle(Theme.text.opacity(enabled ? 0.85 : 0.3))
            .background(LampFace(on: false, tint: Theme.accent))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
    }
}

private struct TabButton: View {
    let tab: AppTab
    var icon = true
    var short = false
    let selected: Bool
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if icon { Image(systemName: tab.systemImage).font(.system(size: 11)) }
                Text((short ? tab.shortTitle : tab.title).uppercased()).font(Theme.caption(10.5)).tracking(0.8).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, icon ? 10 : 8)
            .frame(minHeight: 24)
            .foregroundStyle(selected ? Theme.obsidian : Theme.text.opacity(enabled ? 0.8 : 0.3))
            .background(LampFace(on: selected, tint: Theme.accent))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(enabled ? "\(tab.title): \(tab.subtitle) (⌘\(String(tab.shortcut.character)))" : "\(tab.title) needs a valid model. Fix the Fretboard Designer inputs first.")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct MarkersStatus: View {
    @EnvironmentObject var store: ModelStore

    var body: some View {
        let ok = store.markerErrors.isEmpty
        HStack(spacing: 10) {
            LedDot(on: store.markers.mode != .none, color: ok ? Theme.ok : Theme.danger)
            Text(store.markers.mode == .none ? "NO MARKERS" : (ok ? store.markers.mode.title.uppercased() : "CHECK MARKERS"))
                .font(Theme.caption(10.5)).tracking(1).foregroundStyle(ok ? Theme.text.opacity(0.85) : Theme.danger)
            LedReadout(text: "\(store.pocketCount) POCKETS", color: Theme.haze)
        }
    }
}
