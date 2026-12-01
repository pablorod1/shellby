import SwiftUI
import ShellbyCore

enum SidebarMode: String, CaseIterable, Identifiable {
    case tabs, sessions, projects
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .tabs: return "rectangle.stack"
        case .sessions: return "sparkles"
        case .projects: return "folder"
        }
    }
    var label: String {
        switch self {
        case .tabs: return "Pestañas"
        case .sessions: return "Sesiones"
        case .projects: return "Proyectos"
        }
    }
}

/// Color estable por grupo.
func groupColor(_ name: String) -> Color {
    let palette: [Color] = [
        Color(red: 0.85, green: 0.47, blue: 0.34),  // naranja
        Color(red: 0.36, green: 0.62, blue: 0.95),  // azul
        Color(red: 0.42, green: 0.75, blue: 0.47),  // verde
        Color(red: 0.73, green: 0.52, blue: 0.93),  // violeta
        Color(red: 0.93, green: 0.73, blue: 0.30),  // ámbar
        Color(red: 0.35, green: 0.76, blue: 0.78),  // turquesa
        Color(red: 0.92, green: 0.45, blue: 0.62),  // rosa
    ]
    if name == Placement.otherGroup { return .secondary }
    let h = name.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
    return palette[Int(h % UInt32(palette.count))]
}

struct SidebarView: View {
    let controller: WorkspaceController
    @Bindable var workspace: Workspace
    let usage: UsageModel
    let sessions: SessionsModel
    @AppStorage("sidebarMode") private var mode: SidebarMode = .tabs

    var body: some View {
        VStack(spacing: 0) {
            // Hueco para los semáforos de la ventana.
            Color.clear.frame(height: 30)

            ModePicker(mode: $mode, waitingCount: workspace.tabs.filter { $0.claude?.status == .waiting }.count)
                .padding(.horizontal, 10)
                .padding(.bottom, 8)

            Group {
                switch mode {
                case .tabs: TabsList(controller: controller, workspace: workspace)
                case .sessions: SessionsList(controller: controller, workspace: workspace, sessions: sessions)
                case .projects: ProjectsList(controller: controller, workspace: workspace)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)

            Divider().opacity(0.5)
            UsageCard(usage: usage)
        }
        .frame(minWidth: 210)
    }
}

private struct ModePicker: View {
    @Binding var mode: SidebarMode
    let waitingCount: Int

    var body: some View {
        HStack(spacing: 2) {
            ForEach(SidebarMode.allCases) { m in
                Button { mode = m } label: {
                    HStack(spacing: 5) {
                        Image(systemName: m.icon).font(.system(size: 11, weight: .medium))
                        if mode == m { Text(m.label).font(.system(size: 11.5, weight: .medium)) }
                        if m == .tabs && waitingCount > 0 {
                            Text("\(waitingCount)")
                                .font(.system(size: 9.5, weight: .bold))
                                .padding(.horizontal, 4).padding(.vertical, 1)
                                .background(Capsule().fill(Color.orange))
                                .foregroundStyle(.white)
                        }
                    }
                    .frame(maxWidth: mode == m ? .infinity : nil)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 6).fill(mode == m ? Color.primary.opacity(0.10) : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(mode == m ? .primary : .secondary)
                .help(m.label)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
        .animation(.snappy(duration: 0.18), value: mode)
    }
}

// MARK: - Pestañas

private struct TabsList: View {
    let controller: WorkspaceController
    @Bindable var workspace: Workspace

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                ForEach(workspace.groups) { group in
                    GroupHeader(name: group.name, count: group.tabCount,
                                collapsed: workspace.collapsedGroups.contains(group.name)) {
                        if workspace.collapsedGroups.contains(group.name) {
                            workspace.collapsedGroups.remove(group.name)
                        } else {
                            workspace.collapsedGroups.insert(group.name)
                        }
                    } onAdd: {
                        let path = group.projects.first?.path ?? group.projects.first?.tabs.first?.pwd
                        controller.newTab(cwd: path)
                    }
                    if !workspace.collapsedGroups.contains(group.name) {
                        ForEach(group.projects) { bucket in
                            if let name = bucket.name, group.projects.count > 1 || bucket.tabs.count > 1 {
                                ProjectLabel(name: name)
                            }
                            ForEach(bucket.tabs) { tab in
                                TabRow(tab: tab, selected: tab.id == workspace.selectedID,
                                       indent: bucket.name != nil && (group.projects.count > 1 || bucket.tabs.count > 1),
                                       controller: controller)
                            }
                        }
                    }
                }

                Button { controller.newTab() } label: {
                    Label("Nueva pestaña", systemImage: "plus")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
        }
        .scrollIndicators(.never)
    }
}

private struct GroupHeader: View {
    let name: String
    let count: Int
    let collapsed: Bool
    let onToggle: () -> Void
    let onAdd: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(groupColor(name)).frame(width: 7, height: 7)
            Text(name).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            Text("\(count)").font(.system(size: 10, weight: .medium)).foregroundStyle(.tertiary)
            Spacer()
            if hover {
                Button(action: onAdd) { Image(systemName: "plus").font(.system(size: 10, weight: .semibold)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Nueva pestaña en \(name)")
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(collapsed ? 0 : 90))
        }
        .padding(.horizontal, 8)
        .padding(.top, 10)
        .padding(.bottom, 3)
        .contentShape(Rectangle())
        .onTapGesture(perform: onToggle)
        .onHover { hover = $0 }
    }
}

private struct ProjectLabel: View {
    let name: String
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "folder").font(.system(size: 9))
            Text(name).font(.system(size: 10.5, weight: .medium))
        }
        .foregroundStyle(.tertiary)
        .padding(.leading, 10)
        .padding(.top, 4)
        .padding(.bottom, 1)
    }
}

struct ClaudeGlyph: View {
    let status: ClaudeStatus?

    var body: some View {
        Group {
            switch status {
            case .working?:
                Image(systemName: "sparkle")
                    .foregroundStyle(Color(red: 0.85, green: 0.47, blue: 0.34))
                    .symbolEffect(.pulse, options: .repeating)
            case .waiting?:
                Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
            case .done?:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .idle?:
                Image(systemName: "sparkle").foregroundStyle(Color(red: 0.85, green: 0.47, blue: 0.34).opacity(0.6))
            case nil:
                Image(systemName: "terminal").foregroundStyle(.tertiary)
            }
        }
        .font(.system(size: 11, weight: .semibold))
        .frame(width: 16)
    }
}

private struct TabRow: View {
    let tab: TerminalTab
    let selected: Bool
    let indent: Bool
    let controller: WorkspaceController
    @State private var hover = false
    @State private var renaming = false
    @State private var draft = ""

    var subtitle: String {
        if let c = tab.claude {
            var parts: [String] = []
            switch c.status {
            case .working: parts.append("Trabajando · " + relative(c.since))
            case .waiting: parts.append(c.message ?? "Esperando permiso")
            case .done: parts.append("Terminado")
            case .idle: parts.append(c.model ?? "Claude")
            }
            if let ctx = c.contextPercent { parts.append("ctx \(Int(ctx))%") }
            return parts.joined(separator: " · ")
        }
        let rel: String
        if let root = tab.placement.projectPath, tab.pwd.hasPrefix(root) {
            let r = String(tab.pwd.dropFirst(root.count))
            rel = r.isEmpty ? (root as NSString).lastPathComponent : (root as NSString).lastPathComponent + r
        } else {
            rel = Paths.abbreviate(tab.pwd)
        }
        return rel
    }

    func relative(_ d: Date) -> String {
        let s = Int(Date().timeIntervalSince(d))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m" }
        return "\(s / 3600)h \((s % 3600) / 60)m"
    }

    var body: some View {
        HStack(spacing: 7) {
            ClaudeGlyph(status: tab.claude?.status)
            VStack(alignment: .leading, spacing: 1) {
                if renaming {
                    TextField("Nombre", text: $draft, onCommit: {
                        tab.customTitle = draft.isEmpty ? nil : draft
                        renaming = false
                    })
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                } else {
                    Text(tab.displayTitle)
                        .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                        .lineLimit(1)
                }
                if subtitle != tab.displayTitle {
                // Se refresca cada segundo solo mientras Claude trabaja (contador de tiempo).
                TimelineView(.periodic(from: .now, by: tab.claude?.status == .working ? 1 : 3600)) { _ in
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(tab.claude?.status == .waiting ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
                }
                }
            }
            Spacer(minLength: 0)
            if tab.panes.count > 1 && !hover {
                HStack(spacing: 2) {
                    Image(systemName: "rectangle.split.2x1").font(.system(size: 9))
                    Text("\(tab.panes.count)").font(.system(size: 9.5, weight: .medium))
                }
                .foregroundStyle(.tertiary)
                .help("\(tab.panes.count) paneles")
            }
            if hover {
                Button { controller.close(tab.id) } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Cerrar pestaña (⌘W)")
            } else if tab.needsAttention {
                Circle().fill(tab.claude?.status == .waiting ? Color.orange : Color.accentColor).frame(width: 6, height: 6)
            }
        }
        .padding(.leading, indent ? 14 : 6)
        .padding(.trailing, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(selected ? Color.primary.opacity(0.11) : hover ? Color.primary.opacity(0.05) : .clear)
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { draft = tab.customTitle ?? tab.displayTitle; renaming = true }
        .simultaneousGesture(TapGesture().onEnded { controller.select(tab.id) })
        .onHover { hover = $0 }
        .contextMenu {
            Button("Renombrar…") { draft = tab.customTitle ?? tab.displayTitle; renaming = true }
            if tab.customTitle != nil { Button("Quitar nombre personalizado") { tab.customTitle = nil } }
            Divider()
            Button("Abrir en Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: tab.pwd)) }
            Button("Copiar ruta") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(tab.pwd, forType: .string)
            }
            Button("Nueva pestaña aquí") { controller.newTab(cwd: tab.pwd) }
            Divider()
            Button("Cerrar") { controller.close(tab.id) }
        }
    }
}
