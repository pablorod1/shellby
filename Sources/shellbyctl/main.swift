import Foundation
import ShellbyCore

// shellbyctl hud            → statusLine de Claude Code (stdin JSON → una línea con color)
// shellbyctl hook <evento>  → hook de Claude Code; solo actúa dentro de Shellby (SHELLBY_TAB_ID)

let args = CommandLine.arguments.dropFirst()
let env = ProcessInfo.processInfo.environment
let tabId = env["SHELLBY_TAB_ID"]

func readStdin() -> Data {
    FileHandle.standardInput.readDataToEndOfFile()
}

switch args.first {
case "hud":
    let data = readStdin()
    guard let input = try? JSONDecoder().decode(StatusLineInput.self, from: data) else {
        print("◆ Claude")
        exit(0)
    }
    // Límites oficiales del plan → snapshot para la app.
    input.rateLimitSnapshot?.save()

    if let tabId {
        IPC.send(ShellbyEvent(
            tab: tabId, kind: .hud, sessionId: input.session_id,
            cwd: input.workspace?.current_dir ?? input.cwd,
            contextPercent: input.contextPercent,
            model: input.model?.display_name ?? input.model?.id,
            costUSD: input.cost?.total_cost_usd
        ))
    }
    let dir = input.workspace?.current_dir ?? input.cwd ?? FileManager.default.currentDirectoryPath
    print(StatusLine.render(input, git: StatusLine.gitInfo(for: dir)))

case "hook":
    // Fuera de Shellby no hacemos nada (ni siquiera leemos stdin a fondo).
    guard let tabId, let name = args.dropFirst().first else { exit(0) }
    let data = readStdin()
    let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]

    let kind: ShellbyEvent.Kind
    switch name {
    case "SessionStart": kind = .sessionStart
    case "UserPromptSubmit": kind = .prompt
    case "PostToolUse": kind = .tool
    case "PermissionRequest": kind = .permission
    case "Notification": kind = .notification
    case "Stop": kind = .stop
    case "SessionEnd": kind = .sessionEnd
    default: exit(0)
    }

    var message = obj["message"] as? String
    if kind == .permission, message == nil, let tool = obj["tool_name"] as? String {
        message = "Permiso para \(tool)"
    }
    IPC.send(ShellbyEvent(
        tab: tabId, kind: kind,
        sessionId: obj["session_id"] as? String,
        cwd: obj["cwd"] as? String,
        message: message,
        notificationType: obj["notification_type"] as? String
    ))
    // Sin salida: los hooks no deben alterar el comportamiento de Claude Code.

case "ping":
    let ok = IPC.send(ShellbyEvent(tab: tabId ?? "none", kind: .hud))
    print(ok ? "Shellby está escuchando en \(Paths.socketPath)" : "Shellby no está abierto")

default:
    FileHandle.standardError.write(Data("uso: shellbyctl hud | hook <Evento> | ping\n".utf8))
    exit(2)
}
