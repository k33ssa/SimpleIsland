import Darwin
import Foundation
import IslandCore

/// Самотест Cursor и Antigravity: разбор хуков (примеры полей — из документации Cursor/Antigravity и фикстур
/// hellolib/agent-notify), stdout для агента, хранилище, установщик на временном HOME, полный цикл настоящими процессами.
extension AgentsSelfTest {
    // MARK: - Фикстуры

    nonisolated static let cursorCommon = #""conversation_id": "c0ffee-1", "generation_id": "gen-7", "model": "claude-4.5-sonnet", "cursor_version": "3.2.16", "workspace_roots": ["/Users/me/apps/shop"], "user_email": "me@example.com", "transcript_path": null"#

    nonisolated static func cursorFixture(_ event: String, _ extra: String) -> String {
        "{" + cursorCommon + #", "hook_event_name": ""# + event + "\"" + (extra.isEmpty ? "" : ", " + extra) + "}"
    }

    nonisolated static let agCommon = #""conversationId": "ec33ebf9-0cba-4100-8142-c61503f6c587", "workspacePaths": ["/workspace/project"], "cwd": "/workspace/project", "transcriptPath": "/Users/me/.gemini/antigravity/brain/ec33ebf9/.system_generated/logs/transcript.jsonl", "modelName": "auto", "lastUserInput": "почини тесты""#

    nonisolated static func agFixture(_ event: String, _ extra: String) -> String {
        "{" + agCommon + #", "hookEventName": ""# + event + "\"" + (extra.isEmpty ? "" : ", " + extra) + "}"
    }

    nonisolated static func obj(_ d: Data?) -> [String: Any]? {
        d.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
    }

    // MARK: - Разбор и ответы (без процессов)

    static func ideParseTests() {
        func msg(_ event: String, _ json: String) -> [String: Any]? { HookClient.makeMessage(event: event, payload: parseHook(json)) }

        // Cursor
        let ss = msg("cursor-sessionStart", cursorFixture("sessionStart", #""session_id": "c0ffee-1", "is_background_agent": false, "composer_mode": "agent""#))
        check("cursor sessionStart → sessionstart, agent cursor, session = conversation_id, cwd = workspace root",
              ss?["ev"] as? String == "sessionstart" && ss?["agent"] as? String == "cursor"
              && ss?["session"] as? String == "c0ffee-1" && ss?["cwd"] as? String == "/Users/me/apps/shop", "\(String(describing: ss))")
        let sub = msg("cursor-beforeSubmitPrompt", cursorFixture("beforeSubmitPrompt", #""prompt": "добавь корзину", "attachments": []"#))
        check("cursor beforeSubmitPrompt → userpromptsubmit + prompt", sub?["ev"] as? String == "userpromptsubmit" && sub?["prompt"] as? String == "добавь корзину")
        let sh = msg("cursor-beforeShellExecution", cursorFixture("beforeShellExecution", #""command": "npm test -- --watch=false", "cwd": "/Users/me/apps/shop/web", "sandbox": false"#))
        check("cursor beforeShellExecution → permission Bash {command, cwd}, cwd from payload",
              sh?["ev"] as? String == "permission" && sh?["tool"] as? String == "Bash"
              && (sh?["input"] as? [String: Any])?["command"] as? String == "npm test -- --watch=false"
              && sh?["cwd"] as? String == "/Users/me/apps/shop/web", "\(String(describing: sh))")
        let mcp = msg("cursor-beforeMCPExecution", cursorFixture("beforeMCPExecution", #""tool_name": "create_issue", "tool_input": "{\"title\":\"Bug\",\"labels\":[\"p1\"]}", "mcp_server_name": "github", "command": "npx @mcp/github""#))
        check("cursor beforeMCPExecution → mcp__github__create_issue, tool_input string parsed",
              mcp?["tool"] as? String == "mcp__github__create_issue" && (mcp?["input"] as? [String: Any])?["title"] as? String == "Bug",
              "\(String(describing: mcp))")
        let fe = msg("cursor-afterFileEdit", cursorFixture("afterFileEdit", #""file_path": "/Users/me/apps/shop/web/cart.ts", "edits": [{"old_string": "let n = 0", "new_string": "let n = 1"}]"#))
        check("cursor afterFileEdit → pretooluse Edit with file and strings",
              fe?["ev"] as? String == "pretooluse" && fe?["tool"] as? String == "Edit"
              && (fe?["input"] as? [String: Any])?["new_string"] as? String == "let n = 1")
        let resp = msg("cursor-afterAgentResponse", cursorFixture("afterAgentResponse", #""text": "Готово: корзина работает.\nПодробности…""#))
        check("cursor afterAgentResponse → agentresponse + text", resp?["ev"] as? String == "agentresponse"
              && (resp?["lastMessage"] as? String)?.hasPrefix("Готово") == true)
        let st = msg("cursor-stop", cursorFixture("stop", #""status": "completed", "loop_count": 0"#))
        let ab = msg("cursor-stop", cursorFixture("stop", #""status": "aborted", "loop_count": 0"#))
        let er = msg("cursor-stop", cursorFixture("stop", #""status": "error", "loop_count": 1"#))
        check("cursor stop completed/aborted/error → stop / stop(aborted) / stopfailure",
              st?["ev"] as? String == "stop" && ab?["kind"] as? String == "aborted" && er?["ev"] as? String == "stopfailure")
        let se = msg("cursor-sessionEnd", cursorFixture("sessionEnd", #""session_id": "c0ffee-1", "reason": "window_close", "duration_ms": 45000, "is_background_agent": false, "final_status": "completed""#))
        check("cursor sessionEnd → sessionend", se?["ev"] as? String == "sessionend" && se?["kind"] as? String == "window_close")
        check("cursor unknown event → nil", msg("cursor-afterTabFileEdit", cursorFixture("afterTabFileEdit", "")) == nil)
        // Событие — из hook_event_name, а не из аргумента.
        let byName = msg("cursor-stop", cursorFixture("beforeSubmitPrompt", #""prompt": "x""#))
        check("cursor event taken from hook_event_name", byName?["ev"] as? String == "userpromptsubmit")

        // Antigravity
        let ass = msg("antigravity-SessionStart", agFixture("SessionStart", ""))
        check("antigravity SessionStart → sessionstart, session = conversationId, cwd",
              ass?["ev"] as? String == "sessionstart" && ass?["agent"] as? String == "antigravity"
              && ass?["session"] as? String == "ec33ebf9-0cba-4100-8142-c61503f6c587" && ass?["cwd"] as? String == "/workspace/project")
        check("antigravity PreInvocation → thinking", msg("antigravity-PreInvocation", agFixture("PreInvocation", #""invocationNum": 1, "initialNumSteps": 0"#))?["ev"] as? String == "thinking")
        let run = msg("antigravity-PreToolUse", agFixture("PreToolUse", #""stepIdx": 3, "toolCall": {"id": "toolu_00", "name": "run_command", "args": {"CommandLine": "go test ./...", "Cwd": "/workspace/project", "BypassSandbox": true, "toolSummary": "Run tests"}}"#))
        check("antigravity run_command outside sandbox → permission Bash, CommandLine → command, toolUseId, toolSummary → description",
              run?["ev"] as? String == "permission" && run?["tool"] as? String == "Bash"
              && (run?["input"] as? [String: Any])?["description"] as? String == "Run tests"
              && (run?["input"] as? [String: Any])?["command"] as? String == "go test ./..." && run?["toolUseId"] as? String == "toolu_00",
              "\(String(describing: run))")
        let sandboxed = msg("antigravity-PreToolUse", agFixture("PreToolUse", #""toolCall": {"id": "t0", "name": "run_command", "args": {"CommandLine": "ls", "BypassSandbox": false}}"#))
        check("antigravity run_command in sandbox → pretooluse, no card", sandboxed?["ev"] as? String == "pretooluse" && sandboxed?["tool"] as? String == "Bash")
        // Живой payload 2.39.0: edit_file с Path/Target/Replacement и с Edits[].
        let ed1 = msg("antigravity-PreToolUse", agFixture("PreToolUse", #""toolCall": {"id": "e1", "name": "edit_file", "args": {"Path": "/w/a.go", "Target": "old", "Replacement": "new"}}"#))
        let ed2 = msg("antigravity-PreToolUse", agFixture("PreToolUse", #""toolCall": {"id": "e2", "name": "edit_file", "args": {"Path": "/w/b.go", "Edits": [{"Target": "x1", "Replacement": "y1"}]}}"#))
        let ei1 = ed1?["input"] as? [String: Any], ei2 = ed2?["input"] as? [String: Any]
        check("antigravity edit_file Target/Replacement and Edits[] → Edit diff",
              ed1?["tool"] as? String == "Edit" && ei1?["file_path"] as? String == "/w/a.go" && ei1?["old_string"] as? String == "old"
              && ei1?["new_string"] as? String == "new" && ei2?["old_string"] as? String == "x1" && ei2?["new_string"] as? String == "y1",
              "\(String(describing: ei1)) \(String(describing: ei2))")
        // Диалог без проекта: cwd "" и workspacePaths [] → «Antigravity», а не «config» (каталог hooks.json).
        let noProj = msg("antigravity-SessionStart", #"{"hookEventName": "SessionStart", "conversationId": "c1", "cwd": "", "workspacePaths": []}"#)
        check("footer: only installed, short names; nothing installed → Claude Code",
              AgentsFooter.footerItems(IntegrationState()).map(\.0) == ["Claude Code"]
              && AgentsFooter.footerItems({ var i = IntegrationState(); i.antigravity = .installed; i.claude = .installed; return i }()).map(\.0) == ["Claude", "Antigravity"])
        check("antigravity without project → cwd «Antigravity»", noProj?["cwd"] as? String == "Antigravity", "\(String(describing: noProj?["cwd"]))")
        // Субагент: conversationId ≠ rootConversationId → под родителя, agentId; старт/PreInvocation пропускаем; Stop → subagentstop.
        let subBase = #""conversationId": "sub-1", "rootConversationId": "root-1", "workspacePaths": ["/w"], "cwd": "/w""#
        let subTool = msg("antigravity-PreToolUse", #"{"hookEventName": "PreToolUse", "# + subBase + #", "toolCall": {"id": "s1", "name": "view_file", "args": {"AbsolutePath": "/w/x"}}}"#)
        check("antigravity subagent tool → parent session + agentId", subTool?["session"] as? String == "root-1" && subTool?["agentId"] as? String == "sub-1")
        check("antigravity subagent SessionStart/PreInvocation → skipped",
              msg("antigravity-SessionStart", #"{"hookEventName": "SessionStart", "# + subBase + "}") == nil
              && msg("antigravity-PreInvocation", #"{"hookEventName": "PreInvocation", "# + subBase + "}") == nil)
        let subStop = msg("antigravity-Stop", #"{"hookEventName": "Stop", "terminationReason": "NO_TOOL_CALL", "# + subBase + "}")
        check("antigravity subagent Stop → subagentstop", subStop?["ev"] as? String == "subagentstop" && subStop?["session"] as? String == "root-1")
        let rootStart = msg("antigravity-SessionStart", #"{"hookEventName": "SessionStart", "conversationId": "root-1", "rootConversationId": "root-1"}"#)
        check("antigravity root conversation → own session, no agentId", rootStart?["session"] as? String == "root-1" && rootStart?["agentId"] == nil)
        let view = msg("antigravity-PreToolUse", agFixture("PreToolUse", #""stepIdx": 2, "toolCall": {"id": "t1", "name": "view_file", "args": {"AbsolutePath": "/workspace/project/main.go"}}"#))
        check("antigravity view_file → pretooluse Read file_path", view?["ev"] as? String == "pretooluse" && view?["tool"] as? String == "Read"
              && (view?["input"] as? [String: Any])?["file_path"] as? String == "/workspace/project/main.go")
        let perm = msg("antigravity-PreToolUse", agFixture("PreToolUse", #""stepIdx": 4, "toolCall": {"id": "toolu_01", "name": "ask_permission", "args": {"Action": "write", "Target": "/etc/hosts", "Reason": "Update local dev host mapping"}}"#))
        check("antigravity ask_permission → attention with action/target/reason", perm?["ev"] as? String == "attention"
              && (perm?["message"] as? String) == "просит разрешение: write /etc/hosts — Update local dev host mapping", "\(String(describing: perm?["message"]))")
        let q = msg("antigravity-PreToolUse", agFixture("PreToolUse", #""stepIdx": 7, "toolCall": {"id": "toolu_02", "name": "ask_question", "args": {"questions": [{"question": "Which database migration strategy should I use?", "options": ["Incremental", "Squash"], "is_multi_select": false}]}}"#))
        check("antigravity ask_question → attention with question", q?["ev"] as? String == "attention"
              && (q?["message"] as? String)?.contains("migration strategy") == true)
        let post = msg("antigravity-PostToolUse", agFixture("PostToolUse", #""stepIdx": 3, "toolCall": {"id": "toolu_00", "name": "run_command", "args": {"CommandLine": "go test ./..."}}, "error": """#))
        let postErr = msg("antigravity-PostToolUse", agFixture("PostToolUse", #""stepIdx": 3, "toolCall": {"id": "toolu_00", "name": "run_command", "args": {}}, "error": "exit status 1""#))
        let postNull = msg("antigravity-PostToolUse", agFixture("PostToolUse", #""stepIdx": 5, "toolCall": null"#))
        check("antigravity PostToolUse ok/error/null toolCall", post?["ev"] as? String == "posttooluse"
              && postErr?["ev"] as? String == "posttoolusefailure" && postErr?["message"] as? String == "exit status 1"
              && postNull?["ev"] as? String == "posttooluse" && postNull?["tool"] == nil)
        let stop = msg("antigravity-Stop", agFixture("Stop", #""executionNum": 1, "terminationReason": "NO_TOOL_CALL", "error": "", "fullyIdle": true, "continuationActive": false"#))
        let stopErr = msg("antigravity-Stop", agFixture("Stop", #""executionNum": 1, "terminationReason": "ERROR", "error": "upstream model timeout", "fullyIdle": true"#))
        let stopMax = msg("antigravity-Stop", agFixture("Stop", #""executionNum": 2, "terminationReason": "MAX_INVOCATIONS", "error": "", "fullyIdle": true"#))
        let stopCancel = msg("antigravity-Stop", agFixture("Stop", #""executionNum": 1, "terminationReason": "USER_CANCELED", "error": "", "fullyIdle": true"#))
        check("antigravity Stop: done / error / limit / canceled",
              stop?["ev"] as? String == "stop" && stopErr?["ev"] as? String == "stopfailure" && stopErr?["message"] as? String == "upstream model timeout"
              && stopMax?["ev"] as? String == "stopfailure" && stopCancel?["ev"] as? String == "stop" && stopCancel?["kind"] as? String == "aborted",
              "\(String(describing: stopMax))")
        check("antigravity prompt from lastUserInput", stop?["prompt"] as? String == "почини тесты")

        // Нейтральные ответы и ответы на решение острова.
        func neutral(_ e: String) -> [String: Any]? { obj(IDEHook.neutralOutput(event: e)) }
        check("neutral: cursor shell/MCP → permission allow", neutral("cursor-beforeShellExecution")?["permission"] as? String == "allow"
              && neutral("cursor-beforeMCPExecution")?["permission"] as? String == "allow")
        check("neutral: cursor beforeSubmitPrompt → continue true, stop → {}",
              neutral("cursor-beforeSubmitPrompt")?["continue"] as? Bool == true && neutral("cursor-stop")?.isEmpty == true)
        // PreToolUse: пустой stdout (allow обходит подтверждение Antigravity, {} — отказ; живой 2.39.0).
        check("neutral: antigravity PreToolUse → empty stdout, Stop → decision allow, others {}",
              IDEHook.neutralOutput(event: "antigravity-PreToolUse") == nil && neutral("antigravity-Stop")?["decision"] as? String == "allow"
              && neutral("antigravity-SessionStart")?.isEmpty == true && neutral("antigravity-PostToolUse")?.isEmpty == true)
        check("neutral: claude/codex → nil (empty stdout as before)", IDEHook.neutralOutput(event: "PermissionRequest") == nil
              && IDEHook.neutralOutput(event: "codex-notify") == nil)
        func reply(_ d: String, _ msg: String? = nil, id: String = "r1") -> Data {
            var o: [String: Any] = ["id": id, "decision": d]
            if let msg { o["message"] = msg }
            return (try? JSONSerialization.data(withJSONObject: o)) ?? Data()
        }
        let cDeny = obj(IDEHook.decisionOutput(event: "cursor-beforeShellExecution", reply: reply("deny", "не трогай прод"), requestId: "r1"))
        check("cursor deny → permission deny + user/agent message", cDeny?["permission"] as? String == "deny"
              && (cDeny?["user_message"] as? String)?.contains("не трогай прод") == true && (cDeny?["agent_message"] as? String)?.contains("denied") == true,
              "\(String(describing: cDeny))")
        check("cursor allow → permission allow; ask → ask; pass → nil (neutral stays)",
              obj(IDEHook.decisionOutput(event: "cursor-beforeShellExecution", reply: reply("allow"), requestId: "r1"))?["permission"] as? String == "allow"
              && obj(IDEHook.decisionOutput(event: "cursor-beforeShellExecution", reply: reply("ask"), requestId: "r1"))?["permission"] as? String == "ask"
              && IDEHook.decisionOutput(event: "cursor-beforeShellExecution", reply: reply("pass"), requestId: "r1") == nil)
        check("antigravity allow → allow; deny → deny + reason; ask → ask",
              obj(IDEHook.decisionOutput(event: "antigravity-PreToolUse", reply: reply("allow"), requestId: "r1"))?["decision"] as? String == "allow"
              && obj(IDEHook.decisionOutput(event: "antigravity-PreToolUse", reply: reply("deny", "нет"), requestId: "r1"))?["reason"] as? String == "нет"
              && obj(IDEHook.decisionOutput(event: "antigravity-PreToolUse", reply: reply("ask"), requestId: "r1"))?["decision"] as? String == "ask")
        check("reply for another request id → ignored", IDEHook.decisionOutput(event: "cursor-beforeShellExecution", reply: reply("deny", id: "other"), requestId: "r1") == nil)
    }

    // MARK: - Хранилище

    static func ideStoreTests() {
        let st = AgentsStore()
        var replies: [(Int, [String: Any])] = []
        st.reply = { c, d in replies.append((c, obj(d) ?? [:])) }
        let ckey = "cursor:c0ffee-1"
        func cs() -> AgentSession? { st.sessions.first { $0.id == ckey } }
        feed(st, "cursor-sessionStart", cursorFixture("sessionStart", #""session_id": "c0ffee-1", "composer_mode": "agent""#), ts: 1)
        check("cursor session appears, title Cursor, project shop", cs()?.agent == .cursor && cs()?.project == "shop" && cs()?.subtitle.hasPrefix("Cursor") == true)
        feed(st, "cursor-beforeSubmitPrompt", cursorFixture("beforeSubmitPrompt", #""prompt": "добавь корзину""#), ts: 2)
        // Спрашивать в острове выключено (по умолчанию) → сразу pass, без карточки, активность — команда.
        feed(st, "cursor-beforeShellExecution", cursorFixture("beforeShellExecution", #""command": "npm test", "cwd": "/Users/me/apps/shop""#), ts: 3)
        check("cursor ask off → pass reply, no card, activity «гоняет тесты»",
              replies.last?.1["decision"] as? String == "pass" && !st.hasPrompts && cs()?.status == .working && cs()?.activity == "гоняет тесты",
              "\(replies) \(cs()?.activity ?? "")")
        st.islandAsks.insert(.cursor)
        feed(st, "cursor-beforeShellExecution", cursorFixture("beforeShellExecution", #""command": "rm -rf dist", "cwd": "/Users/me/apps/shop""#), ts: 4)
        check("cursor ask on → card Bash, session waiting", st.currentPrompt?.tool == "Bash" && cs()?.status == .waiting)
        check("card button text for Cursor ask (who)", AskPresentation.make(tool: "AskUserQuestion", input: nil, cwd: nil, agent: .cursor).title == "Cursor спрашивает")
        st.decide(.deny("нет"))
        check("deny → reply deny to hook", replies.last?.1["decision"] as? String == "deny" && replies.last?.1["message"] as? String == "нет")
        feed(st, "cursor-afterAgentResponse", cursorFixture("afterAgentResponse", #""text": "Корзина готова.\nДетали""#), ts: 5)
        feed(st, "cursor-stop", cursorFixture("stop", #""status": "completed""#), ts: 6)
        check("cursor stop → «готово · <ответ из afterAgentResponse>»", cs()?.status == .done && cs()?.activity == "готово · Корзина готова.", cs()?.activity ?? "")
        feed(st, "cursor-beforeSubmitPrompt", cursorFixture("beforeSubmitPrompt", #""prompt": "ещё""#), ts: 7)
        feed(st, "cursor-stop", cursorFixture("stop", #""status": "aborted""#), ts: 8)
        check("cursor aborted → «остановлен», old reply not reused", cs()?.activity == "остановлен", cs()?.activity ?? "")
        feed(st, "cursor-sessionEnd", cursorFixture("sessionEnd", #""reason": "window_close""#), ts: 9)
        check("cursor sessionEnd → ended", cs()?.status == .ended)

        let akey = "antigravity:ec33ebf9-0cba-4100-8142-c61503f6c587"
        func ag() -> AgentSession? { st.sessions.first { $0.id == akey } }
        feed(st, "antigravity-SessionStart", agFixture("SessionStart", ""), ts: 10)
        feed(st, "antigravity-PreInvocation", agFixture("PreInvocation", #""invocationNum": 1"#), ts: 11)
        check("antigravity PreInvocation → working «думает…»", ag()?.status == .working && ag()?.activity == "думает…" && ag()?.agent == .antigravity)
        feed(st, "antigravity-PreToolUse", agFixture("PreToolUse", #""toolCall": {"id": "t1", "name": "view_file", "args": {"AbsolutePath": "/workspace/project/main.go"}}"#), ts: 12)
        check("antigravity view_file → «читает main.go»", ag()?.activity == "читает main.go", ag()?.activity ?? "")
        feed(st, "antigravity-PreToolUse", agFixture("PreToolUse", #""toolCall": {"id": "toolu_01", "name": "ask_permission", "args": {"Action": "write", "Target": "/etc/hosts"}}"#), ts: 13)
        check("antigravity ask_permission → waiting, no card", ag()?.status == .waiting && !st.hasPrompts && ag()?.activity == "просит разрешение: write /etc/hosts",
              ag()?.activity ?? "")
        feed(st, "antigravity-PostToolUse", agFixture("PostToolUse", #""toolCall": {"id": "toolu_01", "name": "ask_permission", "args": {}}"#), ts: 14)
        check("antigravity PostToolUse after ask → working", ag()?.status == .working)
        feed(st, "antigravity-PreToolUse", agFixture("PreToolUse", #""toolCall": {"id": "toolu_02", "name": "run_command", "args": {"CommandLine": "go test ./...", "BypassSandbox": true}}"#), ts: 15)
        check("antigravity run_command ask off → pass", replies.last?.1["decision"] as? String == "pass" && !st.hasPrompts)
        feed(st, "antigravity-Stop", agFixture("Stop", #""terminationReason": "ERROR", "error": "upstream model timeout", "fullyIdle": true"#), ts: 16)
        check("antigravity Stop error → error status", ag()?.status == .error && ag()?.activity.contains("upstream model timeout") == true, ag()?.activity ?? "")
        // Antigravity не шлёт конца сессии: «готово» убирается, как у Codex.
        var done = ag()!
        done.status = .done
        check("antigravity done expires like Codex", st.expiry(of: done) == done.updatedAt.addingTimeInterval(st.codexKeep))
        check("glyphs for new agents", AgentGlyph.symbol(.cursor) == "cursorarrow.rays" && AgentGlyph.symbol(.antigravity) == "arrow.up.circle")
        check("IDE agents flagged, titles", AgentKind.cursor.isIDE && AgentKind.antigravity.isIDE && !AgentKind.claude.isIDE
              && AgentKind.antigravity.title == "Antigravity")
    }

    // MARK: - Установщик (временный HOME, приложения «не найдены» явно)

    static let cursorUserHooks = """
    {
      "version": 1,
      "hooks": {
        "afterFileEdit": [
          {
            "command": "./hooks/format.sh"
          }
        ],
        "beforeShellExecution": [
          {
            "command": "./hooks/block-git.sh",
            "matcher": "git"
          }
        ]
      }
    }

    """

    static let antigravityUserHooks = """
    {
      "my-linter-hook": {
        "PostToolUse": [
          {
            "matcher": "run_command",
            "hooks": [
              {
                "type": "command",
                "command": "./scripts/lint.sh",
                "timeout": 10
              }
            ]
          }
        ]
      }
    }

    """

    static func ideInstallerTests(home: URL) {
        let fm = FileManager.default
        let bin = "/Applications/SimpleIsland.app/Contents/MacOS/SimpleIsland"
        let bin2 = "/Users/x/dist/SimpleIsland.app/Contents/MacOS/SimpleIsland"
        func isUnavailable(_ s: Installer.Status) -> Bool { if case .unavailable = s { return true }; return false }
        // Cursor
        do {
            check("cursor not found → unavailable (graceful)", isUnavailable(Installer.cursorStatus(home: home, bin: bin, appInstalled: false)))
            check("cursor install refuses when not found", (try? Installer.installCursor(home: home, bin: bin, appInstalled: false)) == nil
                  && !fm.fileExists(atPath: Installer.cursorHooks(home: home).path))
            // Есть приложение, но нет ~/.cursor — ставится, файл создаётся.
            let fresh = home.appendingPathComponent("cursor-fresh")
            check("cursor app only → notInstalled", Installer.cursorStatus(home: fresh, bin: bin, appInstalled: true) == .notInstalled)
            _ = try Installer.installCursor(home: fresh, bin: bin, appInstalled: true)
            let fr = try OJSON.parse(Data(contentsOf: Installer.cursorHooks(home: fresh)))
            check("cursor fresh file: version 1 + all events", fr["version"] == .number("1")
                  && Installer.cursorEvents.allSatisfy { fr["hooks"]?[$0.name]?.array?.count == 1 })
            _ = try Installer.uninstallCursor(home: fresh)
            let left = try OJSON.parse(Data(contentsOf: Installer.cursorHooks(home: fresh)))
            check("cursor fresh uninstall → no our hooks left", Installer.cursorOurs(left).isEmpty)

            let url = Installer.cursorHooks(home: home)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(cursorUserHooks.utf8).write(to: url)
            check("cursor with foreign hooks → notInstalled", Installer.cursorStatus(home: home, bin: bin, appInstalled: false) == .notInstalled)
            let o1 = try Installer.installCursor(home: home, bin: bin, appInstalled: false)
            check("cursor install changed + backup = original", o1.changed && o1.backup.flatMap { try? Data(contentsOf: $0) } == Data(cursorUserHooks.utf8))
            let root = try OJSON.parse(Data(contentsOf: url))
            let shell = root["hooks"]?["beforeShellExecution"]?.array ?? []
            check("cursor foreign hook kept first, ours appended", shell.count == 2 && shell.first?["command"]?.string == "./hooks/block-git.sh"
                  && shell.first?["matcher"]?.string == "git" && Installer.isOurs(shell.last?["command"]?.string))
            check("cursor shell hook: command + timeout 60", shell.last?["command"]?.string == "'\(bin)' --hook cursor-beforeShellExecution #simpleisland"
                  && shell.last?["timeout"] == .number("60"), shell.last?["command"]?.string ?? "nil")
            check("cursor afterFileEdit: foreign + ours", root["hooks"]?["afterFileEdit"]?.array?.count == 2)
            check("cursor status installed", Installer.cursorStatus(home: home, bin: bin, appInstalled: false) == .installed)
            let o2 = try Installer.installCursor(home: home, bin: bin, appInstalled: false)
            check("cursor install idempotent", !o2.changed && o2.backup == nil)
            check("cursor status «other path»", Installer.cursorStatus(home: home, bin: bin2, appInstalled: false) == .otherPath(bin))
            _ = try Installer.installCursor(home: home, bin: bin2, appInstalled: false)
            let r2 = try OJSON.parse(Data(contentsOf: url))
            check("cursor reinstall replaces, no duplicates", r2["hooks"]?["beforeShellExecution"]?.array?.count == 2
                  && Installer.cursorStatus(home: home, bin: bin2, appInstalled: false) == .installed)
            // Своя запись без одного события — «устарел».
            var partial = r2
            partial["hooks"]?["stop"] = nil
            try Data((partial.serialized() + "\n").utf8).write(to: url)
            check("cursor missing event → outdated", Installer.cursorStatus(home: home, bin: bin2, appInstalled: false) == .outdated)
            let o3 = try Installer.uninstallCursor(home: home)
            check("cursor uninstall restores bytes", o3.changed && (try? Data(contentsOf: url)) == Data(cursorUserHooks.utf8),
                  (try? String(contentsOf: url, encoding: .utf8)) ?? "")
            check("cursor uninstall again → nothing", (try Installer.uninstallCursor(home: home)).changed == false)
            let broken = Data("{ \"hooks\": [ }".utf8)
            try broken.write(to: url)
            check("cursor broken hooks.json → refuse, untouched", (try? Installer.installCursor(home: home, bin: bin, appInstalled: false)) == nil
                  && (try? Data(contentsOf: url)) == broken && isUnavailable(Installer.cursorStatus(home: home, bin: bin, appInstalled: false)))
            try Data("{\"version\": 1, \"hooks\": []}".utf8).write(to: url)
            check("cursor hooks not an object → refuse", (try? Installer.installCursor(home: home, bin: bin, appInstalled: false)) == nil)
        } catch { check("cursor installer", false, "\(error)") }

        // Antigravity
        do {
            let h = home.appendingPathComponent("ag")
            check("antigravity not found → unavailable (graceful)", isUnavailable(Installer.antigravityStatus(home: h, bin: bin, appInstalled: false)))
            check("antigravity install refuses when not found", (try? Installer.installAntigravity(home: h, bin: bin, appInstalled: false)) == nil
                  && !fm.fileExists(atPath: Installer.antigravityHooks(home: h).path))
            // Есть каталог приложения (~/.gemini/antigravity), hooks.json ещё нет.
            try fm.createDirectory(at: h.appendingPathComponent(".gemini/antigravity"), withIntermediateDirectories: true)
            check("antigravity data dir → notInstalled", Installer.antigravityStatus(home: h, bin: bin, appInstalled: false) == .notInstalled)
            _ = try Installer.installAntigravity(home: h, bin: bin, appInstalled: false)
            check("antigravity fresh install → installed", Installer.antigravityStatus(home: h, bin: bin, appInstalled: false) == .installed)
            _ = try Installer.uninstallAntigravity(home: h)
            check("antigravity fresh uninstall → {}", (try? String(contentsOf: Installer.antigravityHooks(home: h), encoding: .utf8)) == "{}\n")

            let url = Installer.antigravityHooks(home: h)
            try Data(antigravityUserHooks.utf8).write(to: url)
            let o1 = try Installer.installAntigravity(home: h, bin: bin, appInstalled: false)
            check("antigravity install changed + backup", o1.changed && o1.backup != nil)
            let root = try OJSON.parse(Data(contentsOf: url))
            if case .object(let o) = root { check("antigravity foreign named hook kept first, ours named «simpleisland»", o.map(\.0) == ["my-linter-hook", "simpleisland"]) }
            let ours = root["simpleisland"]
            let pre = ours?["PreToolUse"]?.array?.first
            check("antigravity PreToolUse: matcher * + command type, timeout 60", pre?["matcher"]?.string == "*"
                  && pre?["hooks"]?.array?.first?["type"]?.string == "command" && pre?["hooks"]?.array?.first?["timeout"] == .number("60"))
            let stopCmd = ours?["Stop"]?.array?.first?["command"]?.string ?? ""
            check("antigravity Stop: flat handler with neutral fallback", stopCmd == "'\(bin)' --hook antigravity-Stop || printf '%s\\n' '{\"decision\":\"allow\"}' #simpleisland", stopCmd)
            check("antigravity binary parsed from command", Installer.binary(ofCommand: stopCmd) == bin)
            check("antigravity all events", Installer.antigravityEvents.allSatisfy { ours?[$0.name]?.array?.count == 1 })
            check("antigravity status installed", Installer.antigravityStatus(home: h, bin: bin, appInstalled: false) == .installed)
            check("antigravity install idempotent", (try Installer.installAntigravity(home: h, bin: bin, appInstalled: false)).changed == false)
            check("antigravity status «other path»", Installer.antigravityStatus(home: h, bin: bin2, appInstalled: false) == .otherPath(bin))
            var disabled = root
            disabled["simpleisland"]?["enabled"] = .bool(false)
            try Data((disabled.serialized() + "\n").utf8).write(to: url)
            check("antigravity disabled by user → outdated (reconnect re-enables)", Installer.antigravityStatus(home: h, bin: bin, appInstalled: false) == .outdated)
            _ = try Installer.installAntigravity(home: h, bin: bin, appInstalled: false)
            let o3 = try Installer.uninstallAntigravity(home: h)
            check("antigravity uninstall restores bytes", o3.changed && (try? Data(contentsOf: url)) == Data(antigravityUserHooks.utf8),
                  (try? String(contentsOf: url, encoding: .utf8)) ?? "")
            try Data("{\"simpleisland\": [1]}".utf8).write(to: url)
            check("antigravity foreign-shaped key → refuse", (try? Installer.installAntigravity(home: h, bin: bin, appInstalled: false)) == nil)
            let broken = Data("{ nope".utf8)
            try broken.write(to: url)
            check("antigravity broken hooks.json → refuse, untouched", (try? Installer.installAntigravity(home: h, bin: bin, appInstalled: false)) == nil
                  && (try? Data(contentsOf: url)) == broken)
        } catch { check("antigravity installer", false, "\(error)") }
    }

    // MARK: - Настоящими процессами (фоновый поток, сервер уже слушает `sock`)

    nonisolated static func ideHookFlows(bin: String, sock: String, tmp: String, store ref: UncheckedRef) {
        let env = ["SIMPLEISLAND_AGENTS_SOCK": sock]
        let none = ["SIMPLEISLAND_AGENTS_SOCK": tmp + "/none.sock"]
        let shell = cursorFixture("beforeShellExecution", #""command": "git push --force", "cwd": "/Users/me/apps/shop""#)

        // Острова нет: нейтральный JSON, exit 0 — а не пустой stdout (Cursor счёл бы пустой ответ отказом).
        let n1 = hook(bin, "cursor-beforeShellExecution", shell, env: none)
        check("e2e cursor no server → {\"permission\":\"allow\"}, exit 0", obj(Data(n1.out.utf8))?["permission"] as? String == "allow" && n1.status == 0, n1.out)
        let n2 = hook(bin, "cursor-beforeShellExecution", "not json", env: env)
        check("e2e cursor garbage stdin → neutral allow", obj(Data(n2.out.utf8))?["permission"] as? String == "allow" && n2.status == 0, n2.out)
        let n3 = hook(bin, "antigravity-PreToolUse", agFixture("PreToolUse", #""toolCall": {"id": "x", "name": "run_command", "args": {"CommandLine": "ls"}}"#), env: none)
        check("e2e antigravity no server → empty stdout (Antigravity's own policy), exit 0", n3.out.isEmpty && n3.status == 0, n3.out)
        let n4 = hook(bin, "cursor-beforeSubmitPrompt", cursorFixture("beforeSubmitPrompt", #""prompt": "hi""#), env: none)
        check("e2e cursor beforeSubmitPrompt no server → continue true", obj(Data(n4.out.utf8))?["continue"] as? Bool == true, n4.out)

        // Со спросом выключенным — сразу нейтральный ответ, сессия видна.
        let ckey = "cursor:c0ffee-1"
        let s1 = hook(bin, "cursor-sessionStart", cursorFixture("sessionStart", #""session_id": "c0ffee-1""#), env: env)
        check("e2e cursor sessionStart → {} + session", s1.out.trimmingCharacters(in: .whitespacesAndNewlines) == "{}"
              && wait(ref) { $0.sessions.contains { $0.id == ckey && $0.agent == .cursor } }, s1.out)
        let p1 = hook(bin, "cursor-beforeShellExecution", shell, env: env)
        check("e2e cursor ask off → allow quickly, no card", obj(Data(p1.out.utf8))?["permission"] as? String == "allow" && p1.elapsed < 3
              && !onMain(ref) { $0.hasPrompts }, "\(p1.out) \(p1.elapsed)")

        // Спрос включён: карточка → «Отклонить» → permission deny.
        onMain(ref) { $0.islandAsks.insert(.cursor); $0.islandAsks.insert(.antigravity) }
        guard let h1 = startHook(bin, ["--hook", "cursor-beforeShellExecution"], stdin: shell, env: env) else { check("start cursor hook", false); return }
        check("e2e cursor ask on → card «git push --force»", wait(ref) { ($0.currentPrompt?.input?["command"]?.stringValue) == "git push --force" })
        onMain(ref) { $0.decide(.deny("не пушь силой")) }
        let d1 = obj(Data(finish(h1).out.utf8))
        check("e2e cursor deny → permission deny with reason", d1?["permission"] as? String == "deny"
              && (d1?["user_message"] as? String)?.contains("не пушь силой") == true, "\(String(describing: d1))")
        guard let h2 = startHook(bin, ["--hook", "cursor-beforeShellExecution"], stdin: shell, env: env) else { return }
        _ = wait(ref) { $0.hasPrompts }
        onMain(ref) { $0.decide(.allow) }
        check("e2e cursor allow → permission allow", obj(Data(finish(h2).out.utf8))?["permission"] as? String == "allow")
        // Таймаут — нейтральный ответ (а не пусто).
        guard let h3 = startHook(bin, ["--hook", "cursor-beforeShellExecution"], stdin: shell,
                                 env: env.merging(["SIMPLEISLAND_HOOK_TIMEOUT": "1"]) { $1 }) else { return }
        let a3 = finish(h3)
        check("e2e cursor timeout → neutral allow, exit 0", obj(Data(a3.out.utf8))?["permission"] as? String == "allow" && a3.status == 0, a3.out)
        _ = wait(ref) { !$0.hasPrompts }

        // Antigravity: run_command → «Разрешить» → auto_approve; «в приложение» → ask; Stop → allow.
        let akey = "antigravity:ec33ebf9-0cba-4100-8142-c61503f6c587"
        let run = agFixture("PreToolUse", #""stepIdx": 3, "toolCall": {"id": "toolu_09", "name": "run_command", "args": {"CommandLine": "make deploy", "BypassSandbox": true}}"#)
        guard let g1 = startHook(bin, ["--hook", "antigravity-PreToolUse"], stdin: run, env: env) else { return }
        check("e2e antigravity ask on → card", wait(ref) { $0.currentPrompt?.tool == "Bash" && $0.focusedPromptSession?.id == akey })
        onMain(ref) { $0.decide(.allow) }
        check("e2e antigravity allow → allow", obj(Data(finish(g1).out.utf8))?["decision"] as? String == "allow")
        guard let g2 = startHook(bin, ["--hook", "antigravity-PreToolUse"], stdin: run, env: env) else { return }
        _ = wait(ref) { $0.hasPrompts }
        onMain(ref) { $0.decide(.terminal) }
        check("e2e antigravity «answer in app» → decision ask", obj(Data(finish(g2).out.utf8))?["decision"] as? String == "ask")
        let view = hook(bin, "antigravity-PreToolUse", agFixture("PreToolUse", #""toolCall": {"id": "t5", "name": "view_file", "args": {"AbsolutePath": "/workspace/project/README.md"}}"#), env: env)
        check("e2e antigravity non-command tool → empty stdout, no wait", view.out.isEmpty && view.elapsed < 3, view.out)
        let inBox = hook(bin, "antigravity-PreToolUse", agFixture("PreToolUse", #""toolCall": {"id": "t6", "name": "run_command", "args": {"CommandLine": "ls", "BypassSandbox": false}}"#), env: env)
        check("e2e antigravity sandboxed command with ask on → no card, empty stdout", inBox.out.isEmpty && inBox.elapsed < 3
              && !onMain(ref) { $0.hasPrompts }, inBox.out)
        let stop = hook(bin, "antigravity-Stop", agFixture("Stop", #""executionNum": 1, "terminationReason": "NO_TOOL_CALL", "error": "", "fullyIdle": true"#), env: env)
        check("e2e antigravity Stop → decision allow + session done", obj(Data(stop.out.utf8))?["decision"] as? String == "allow"
              && wait(ref) { $0.sessions.first { $0.id == akey }?.status == .done }, stop.out)
        onMain(ref) { $0.islandAsks = [.claude, .codex] }

        // Команда установщика Antigravity целиком через sh: бинаря нет → нейтральный JSON (fail-closed не сработает).
        let cmd = Installer.antigravityCommand(bin: tmp + "/no-such-SimpleIsland", event: "PreToolUse")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", cmd]
        let out = Pipe(), inp = Pipe()
        p.standardOutput = out; p.standardInput = inp; p.standardError = FileHandle.nullDevice
        if (try? p.run()) != nil {
            inp.fileHandleForWriting.write(Data("{}".utf8)); try? inp.fileHandleForWriting.close()
            let o = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            check("antigravity PreToolUse command with missing binary → empty stdout, exit 0 (never allow)",
                  o.isEmpty && p.terminationStatus == 0, String(data: o, encoding: .utf8) ?? "")
        } else { check("run /bin/sh", false) }
        // И с настоящим бинарём через sh — вывод хука один (без запасного printf).
        let real = Process()
        real.executableURL = URL(fileURLWithPath: "/bin/sh")
        real.arguments = ["-c", Installer.antigravityCommand(bin: bin, event: "Stop")]
        var e = ProcessInfo.processInfo.environment; e["SIMPLEISLAND_AGENTS_SOCK"] = tmp + "/none.sock"; real.environment = e
        let rout = Pipe(), rin = Pipe()
        real.standardOutput = rout; real.standardInput = rin; real.standardError = FileHandle.nullDevice
        if (try? real.run()) != nil {
            rin.fileHandleForWriting.write(Data(agFixture("Stop", #""terminationReason": "NO_TOOL_CALL""#).utf8)); try? rin.fileHandleForWriting.close()
            let o = String(data: rout.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            real.waitUntilExit()
            check("antigravity command with real binary → exactly one JSON line", o == "{\"decision\":\"allow\"}\n", o)
        }
    }
}
