import XCTest
@testable import ShellbyCore

final class TOMLTests: XCTestCase {
    func testDefaultTemplateParses() throws {
        let config = try ProjectsConfig.parse(ProjectsConfig.defaultTemplate)
        XCTAssertEqual(config.root, Paths.home + "/Dev")
        XCTAssertTrue(config.projects.isEmpty)
    }

    func testProjects() throws {
        let config = try ProjectsConfig.parse("""
        [settings]
        root = "~/Code"
        group_order = ["Acme", "Personal"]

        [groups]
        "acme-cloud" = "Acme"

        [[project]]
        name = "Acme API"
        group = "Acme"
        path = "~/Code/acme-cloud/api"

        [[project.tab]]
        title = "dev"
        command = "npm run dev"

        [[project.tab]]
        title = "tests"
        command = "npm test"
        cwd = "packages/core"

        [[project]]
        path = "~/Code/blog"
        """)
        XCTAssertEqual(config.root, Paths.home + "/Code")
        XCTAssertEqual(config.groupNames["acme-cloud"], "Acme")
        XCTAssertEqual(config.groupOrder, ["Acme", "Personal"])
        XCTAssertEqual(config.projects.count, 2)
        XCTAssertEqual(config.projects[0].tabs, [TabSpec(title: "dev", command: "npm run dev"),
                                                 TabSpec(title: "tests", command: "npm test", cwd: "packages/core")])
        XCTAssertEqual(config.projects[0].resolvedCwd(for: config.projects[0].tabs[1]), Paths.home + "/Code/acme-cloud/api/packages/core")
        XCTAssertEqual(config.projects[1].name, "blog")
    }

    func testValues() throws {
        let doc = try TOML.parse("""
        a = "x # no es comentario" # sí lo es
        b = 'lit\\n'
        n = 1_000
        f = 1.5
        t = true
        arr = [
          "uno",  # comentario
          "dos",
        ]
        inline = { k = "v", n = 2 }
        [x.y]
        z = "\\"q\\""
        """)
        XCTAssertEqual(doc["a"], .string("x # no es comentario"))
        XCTAssertEqual(doc["b"], .string("lit\\n"))
        XCTAssertEqual(doc["n"], .int(1000))
        XCTAssertEqual(doc["f"], .double(1.5))
        XCTAssertEqual(doc["t"], .bool(true))
        XCTAssertEqual(doc["arr"], .array([.string("uno"), .string("dos")]))
        XCTAssertEqual(doc["inline"]?["n"], .int(2))
        XCTAssertEqual(doc["x"]?["y"]?["z"], .string("\"q\""))
    }

    func testErrors() {
        XCTAssertThrowsError(try TOML.parse("a = "))
        XCTAssertThrowsError(try TOML.parse("a = 1\na = 2"))
        XCTAssertThrowsError(try TOML.parse("[sin cerrar"))
    }
}

final class GroupingTests: XCTestCase {
    func testPlacement() throws {
        let tmp = NSTemporaryDirectory() + "shellby-test-\(UUID().uuidString)"
        let repo = tmp + "/acme-cloud/acme-api"
        try FileManager.default.createDirectory(atPath: repo + "/.git", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: repo + "/src/app", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: tmp) }

        let config = ProjectsConfig(
            root: tmp,
            groupNames: ["acme-cloud": "Acme"],
            groupOrder: ["Personal", "Acme"],
            projects: [ProjectSpec(name: "Landing", group: "Web", path: tmp + "/acme-cloud/landing")]
        )
        let g = Grouper(config: config)

        XCTAssertEqual(g.place(repo + "/src/app"), Placement(group: "Acme", project: "acme-api", projectPath: repo))
        XCTAssertEqual(g.place(tmp + "/acme-cloud/landing/x"), Placement(group: "Web", project: "Landing", projectPath: tmp + "/acme-cloud/landing"))
        XCTAssertEqual(g.place(tmp + "/blog").group, "Blog")
        XCTAssertEqual(g.place("/tmp").group, Placement.otherGroup)
        XCTAssertEqual(g.sortGroups(["Otros", "Zeta", "Acme", "Personal", "Beta"]), ["Personal", "Acme", "Beta", "Zeta", "Otros"])
    }
}

final class UsageTests: XCTestCase {
    func testScannerDedupesAndPrices() throws {
        let tmp = NSTemporaryDirectory() + "shellby-usage-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: tmp + "/proj", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let ts = iso.string(from: Date())
        func line(_ id: String) -> String {
            #"{"type":"assistant","timestamp":"\#(ts)","requestId":"r\#(id)","cwd":"/x","message":{"id":"m\#(id)","model":"claude-opus-5-5","usage":{"input_tokens":1000000,"output_tokens":1000000,"cache_read_input_tokens":0,"cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":1000000}}}}"#
        }
        let file = tmp + "/proj/s.jsonl"
        // Misma respuesta repetida (un bloque por línea) + una línea incompleta al final.
        try (line("1") + "\n" + line("1") + "\n" + #"{"type":"user"}"# + "\n" + line("2").prefix(30)).write(toFile: file, atomically: true, encoding: .utf8)

        let scanner = UsageScanner(root: tmp)
        var s = scanner.scan()
        let today = s.day(Date())
        XCTAssertEqual(today.messages, 1)
        // 1M input × $4 + 1M output × $20 + 1M cache 1h × $8
        XCTAssertEqual(today.costUSD, 32, accuracy: 0.001)

        // Completar la línea: la segunda pasada solo lee lo nuevo.
        let h = try FileHandle(forWritingTo: URL(fileURLWithPath: file))
        try h.seekToEnd()
        try h.write(contentsOf: Data((line("2").dropFirst(30) + "\n").utf8))
        try h.close()
        s = scanner.scan()
        XCTAssertEqual(s.day(Date()).messages, 2)
        XCTAssertEqual(s.todayByCwd["/x"]?.messages, 2)
    }

    func testDisplayName() {
        XCTAssertEqual(Pricing.displayName("claude-opus-5-5"), "Opus 5.5")
        XCTAssertEqual(Pricing.displayName("claude-fable-5-2"), "Fable 5.2")
        XCTAssertEqual(Pricing.price(for: "claude-opus-5-5")?.input, 4)
        XCTAssertEqual(Pricing.price(for: "claude-opus-5")?.input, 5)
    }
}

final class StatusLineTests: XCTestCase {
    func testRender() throws {
        let json = #"""
        {"model":{"id":"claude-opus-5-5","display_name":"Opus 5.5"},"workspace":{"current_dir":"/a/my-app","project_dir":"/a/my-app"},
         "context_window":{"used_percentage":48},"cost":{"total_cost_usd":3.12},
         "rate_limits":{"five_hour":{"used_percentage":31,"resets_at":1000000000},"seven_day":{"used_percentage":52}}}
        """#
        let input = try JSONDecoder().decode(StatusLineInput.self, from: Data(json.utf8))
        let out = StatusLine.render(input, git: .init(branch: "main", dirty: true), now: Date(timeIntervalSince1970: 1000000000 - 8040))
        let plain = out.replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression)
        XCTAssertEqual(plain, "◆ Opus 5.5 │ my-app main* │ ctx ████░░░░ 48% │ 5h ██░░░░ 31% ↻2h14m │ sem ███░░░ 52% │ $3.12")
        XCTAssertEqual(input.rateLimitSnapshot?.fiveHour?.usedPercentage, 31)
    }
}

final class SessionIndexTests: XCTestCase {
    func testParse() throws {
        let tmp = NSTemporaryDirectory() + "shellby-sess-\(UUID().uuidString).jsonl"
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        let text = """
        {"type":"mode","mode":"normal"}
        {"type":"user","isMeta":true,"cwd":"/x/y","message":{"role":"user","content":"<local-command-caveat>bla</local-command-caveat>"}}
        {"type":"user","cwd":"/x/y","gitBranch":"main","message":{"role":"user","content":"Arregla el login\\npor favor"}}
        {"type":"ai-title","aiTitle":"Arreglar login"}
        """
        try text.write(toFile: tmp, atomically: true, encoding: .utf8)
        let info = try XCTUnwrap(SessionIndex.parse(path: tmp, mtime: Date(), size: text.utf8.count))
        XCTAssertEqual(info.cwd, "/x/y")
        XCTAssertEqual(info.title, "Arreglar login")
        XCTAssertEqual(info.firstPrompt, "Arregla el login por favor")
        XCTAssertEqual(info.gitBranch, "main")
    }

    func testIPCRoundTrip() throws {
        let path = NSTemporaryDirectory() + "sb-\(UInt32.random(in: 0...99999)).sock"
        let got = expectation(description: "evento")
        let listener = IPC.Listener(path: path, queue: .global()) { ev in
            XCTAssertEqual(ev.kind, .permission)
            XCTAssertEqual(ev.tab, "T1")
            got.fulfill()
        }
        XCTAssertNotNil(listener)
        XCTAssertTrue(IPC.send(ShellbyEvent(tab: "T1", kind: .permission, message: String(repeating: "x", count: 5000)), to: path))
        wait(for: [got], timeout: 2)
        _ = listener
    }
}

final class SplitTreeTests: XCTestCase {
    func testInsertRemoveLayout() {
        let a = UUID(), b = UUID(), c = UUID()
        var t = SplitNode.leaf(a)
        t = t.inserting(b, at: a, direction: .right)     // a | b
        t = t.inserting(c, at: b, direction: .down)      // a | (b / c)
        XCTAssertEqual(t.leaves, [a, b, c])

        var frames: [UUID: CGRect] = [:]
        var divs: [SplitNode.Divider] = []
        t.layout(in: CGRect(x: 0, y: 0, width: 201, height: 101), divider: 1, frames: &frames, dividers: &divs)
        XCTAssertEqual(divs.count, 2)
        XCTAssertEqual(frames[a]?.width, 100)
        XCTAssertEqual(frames[b]?.minX, 101)
        XCTAssertGreaterThan(frames[b]!.minY, frames[c]!.minY) // b arriba de c

        XCTAssertEqual(t.nearestSplit(containing: c, axis: .vertical)?.paneIsFirst, false)
        XCTAssertEqual(t.nearestSplit(containing: c, axis: .horizontal)?.paneIsFirst, false)
        XCTAssertNil(SplitNode.leaf(a).nearestSplit(containing: a, axis: .horizontal))

        let removed = t.removing(b)!
        XCTAssertEqual(removed.leaves, [a, c])
        XCTAssertNil(SplitNode.leaf(a).removing(a))

        // Izquierda: el nuevo va primero.
        XCTAssertEqual(SplitNode.leaf(a).inserting(b, at: a, direction: .left).leaves, [b, a])
    }

    func testEqualizeAndRatioClamp() {
        let a = UUID(), b = UUID(), c = UUID()
        let t = SplitNode.leaf(a).inserting(b, at: a, direction: .right).inserting(c, at: b, direction: .right)
        guard case .split(let id, _, let ratio, _, _) = t.equalized() else { return XCTFail() }
        XCTAssertEqual(ratio, 1.0 / 3.0, accuracy: 0.001)
        guard case .split(_, _, let clamped, _, _) = t.settingRatio(id, 5) else { return XCTFail() }
        XCTAssertEqual(clamped, 0.92)
    }
}

final class FuzzyTests: XCTestCase {
    func testScoring() {
        XCTAssertNil(FuzzyMatch.score("xyz", in: "acme-backoffice"))
        XCTAssertNotNil(FuzzyMatch.score("abo", in: "acme-backoffice"))
        XCTAssertNotNil(FuzzyMatch.score("creacion", in: "Creación de webs"))
        // Prefijo e inicio de palabra ganan a coincidencias dispersas.
        XCTAssertGreaterThan(FuzzyMatch.score("crm", in: "acme-crm")!, FuzzyMatch.score("crm", in: "carrera mala")!)
        XCTAssertGreaterThan(FuzzyMatch.score("acm", in: "acme")!, FuzzyMatch.score("acm", in: "la acmé")!)
        XCTAssertEqual(FuzzyMatch.score("", in: "x"), 0)
    }
}
