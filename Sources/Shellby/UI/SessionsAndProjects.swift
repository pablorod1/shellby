import SwiftUI
import ShellbyCore

// MARK: - Sesiones de Claude Code

struct SessionsList: View {
    let controller: WorkspaceController
    let workspace: Workspace
    let sessions: SessionsModel
    @State private var query = ""
    @State private var groupFilter: String?

    private var filtered: [ClaudeSessionInfo] {
        sessions.sessions.filter { s in
            if let g = groupFilter, workspace.grouper.place(s.cwd).group != g { return false }
            guard !query.isEmpty else { return true }
            let q = query.lowercased()
            return s.title.lowercased().contains(q)
                || (s.firstPrompt?.lowercased().contains(q) ?? false)
                || s.cwd.lowercased().contains(q)
        }
    }

    private var groupNames: [String] {
        workspace.grouper.sortGroups(Array(Set(sessions.sessions.map { workspace.grouper.place($0.cwd).group })))
    }

    private func bucket(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "Hoy" }
        if cal.isDateInYesterday(d) { return "Ayer" }
        if d > Date().addingTimeInterval(-7 * 86400) { return "Esta semana" }
        return "Anteriores"
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.tertiary)
                TextField("Buscar sesiones", text: $query).textFieldStyle(.plain).font(.system(size: 12))
                if sessions.loading { ProgressView().controlSize(.mini) }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.05)))
            .padding(.horizontal, 10)

            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    FilterChip(label: "Todas", color: .secondary, active: groupFilter == nil) { groupFilter = nil }
                    ForEach(groupNames, id: \.self) { g in
                        FilterChip(label: g, color: groupColor(g), active: groupFilter == g) { groupFilter = groupFilter == g ? nil : g }
                    }
                }
                .padding(.horizontal, 10)
            }
            .scrollIndicators(.never)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    let active = workspace.activeClaudePanes
                    if !active.isEmpty && query.isEmpty {
                        SectionTitle("Activas")
                        ForEach(active, id: \.1.id) { tab, pane in
                            Button { controller.select(tab.id) } label: {
                                HStack(spacing: 7) {
                                    ClaudeGlyph(status: pane.claude?.status)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(pane.displayTitle).font(.system(size: 12.5)).lineLimit(1)
                                        Text([tab.placement.group, tab.placement.project].compactMap { $0 }.joined(separator: " · "))
                                            .font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 6).padding(.vertical, 5)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(RowButtonStyle())
                        }
                    }

                    let items = filtered
                    let buckets = ["Hoy", "Ayer", "Esta semana", "Anteriores"]
                    ForEach(buckets, id: \.self) { b in
                        let rows = items.filter { bucket($0.modified) == b }
                        if !rows.isEmpty {
                            SectionTitle(b)
                            ForEach(rows) { s in SessionRow(session: s, placement: workspace.grouper.place(s.cwd)) { controller.resume(session: s) } }
                        }
                    }
                    if items.isEmpty && !sessions.loading {
                        Text(query.isEmpty ? "No hay sesiones" : "Sin resultados")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity).padding(.top, 20)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .scrollIndicators(.never)
        }
        .onAppear { sessions.refresh() }
    }
}

private struct SessionRow: View {
    let session: ClaudeSessionInfo
    let placement: Placement
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 7) {
                Circle().fill(groupColor(placement.group)).frame(width: 6, height: 6).padding(.top, 5).padding(.horizontal, 5)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.title).font(.system(size: 12.5)).lineLimit(2)
                    HStack(spacing: 4) {
                        Text(placement.project ?? (session.cwd as NSString).lastPathComponent)
                        if let b = session.gitBranch, b != "HEAD" { Text("·"); Text(b) }
                        Text("·")
                        Text(session.modified, format: .relative(presentation: .named))
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4).padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle())
        .help((session.firstPrompt ?? session.title) + "\n\n" + Paths.abbreviate(session.cwd) + "\nClic: claude --resume")
        .contextMenu {
            Button("Reanudar en pestaña nueva", action: action)
            Button("Copiar comando") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("cd \(session.cwd) && claude --resume \(session.id)", forType: .string)
            }
            Button("Copiar ID de sesión") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(session.id, forType: .string)
            }
        }
    }
}

// MARK: - Proyectos (projects.toml)

struct ProjectsList: View {
    let controller: WorkspaceController
    let workspace: Workspace

    var body: some View {
        let projects = workspace.config.projects
        let groups = workspace.grouper.sortGroups(Array(Set(projects.map { $0.group ?? workspace.grouper.groupName(forPath: $0.path) })))
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                if let err = workspace.configError {
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11)).foregroundStyle(.orange)
                        .padding(8)
                }
                ForEach(groups, id: \.self) { g in
                    HStack(spacing: 6) {
                        Circle().fill(groupColor(g)).frame(width: 7, height: 7)
                        Text(g).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8).padding(.top, 10).padding(.bottom, 3)

                    ForEach(projects.filter { ($0.group ?? workspace.grouper.groupName(forPath: $0.path)) == g }) { p in
                        ProjectRow(project: p, openCount: workspace.tabs.filter { $0.pwd.hasPrefix(p.path) }.count) {
                            controller.open(project: p)
                        }
                    }
                }
                if projects.isEmpty && workspace.configError == nil {
                    Text("Añade proyectos en projects.toml para abrir sus pestañas de golpe.")
                        .font(.system(size: 11.5)).foregroundStyle(.secondary).padding(10)
                }

                HStack {
                    Button {
                        NSWorkspace.shared.open(URL(fileURLWithPath: Paths.projectsFile))
                    } label: { Label("Editar projects.toml", systemImage: "square.and.pencil") }
                    Spacer()
                    Button { workspace.reloadConfig() } label: { Image(systemName: "arrow.clockwise") }
                        .help("Recargar")
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.top, 12)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
        }
        .scrollIndicators(.never)
    }
}

private struct ProjectRow: View {
    let project: ProjectSpec
    let openCount: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "play.fill").font(.system(size: 9)).foregroundStyle(.secondary).frame(width: 14)
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(project.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                        if openCount > 0 {
                            Text("\(openCount) abiertas").font(.system(size: 9.5)).foregroundStyle(.tertiary)
                        }
                    }
                    HStack(spacing: 3) {
                        ForEach(Array(project.tabs.enumerated()), id: \.offset) { _, t in
                            Text(t.title ?? t.command ?? "shell")
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.07)))
                        }
                    }
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6).padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle())
        .help(Paths.abbreviate(project.path))
    }
}

// MARK: - Piezas comunes

struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 8).padding(.top, 10).padding(.bottom, 2)
    }
}

struct FilterChip: View {
    let label: String
    let color: Color
    let active: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Circle().fill(color).frame(width: 5, height: 5)
                Text(label).font(.system(size: 10.5, weight: .medium))
            }
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Capsule().fill(active ? Color.primary.opacity(0.12) : Color.primary.opacity(0.04)))
        }
        .buttonStyle(.plain)
        .foregroundStyle(active ? .primary : .secondary)
    }
}

struct RowButtonStyle: ButtonStyle {
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 7).fill(
                configuration.isPressed ? Color.primary.opacity(0.12) : hover ? Color.primary.opacity(0.05) : .clear))
            .onHover { hover = $0 }
    }
}
