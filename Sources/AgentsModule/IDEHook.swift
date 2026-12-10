import Foundation

/// Хуки Cursor (`--hook cursor-<событие>`) и Google Antigravity (`--hook antigravity-<Событие>`): разбор stdin в строку
/// протокола острова и stdout для агента. Форматы — docs/RESEARCH.md «Cursor и Antigravity» (по документации и чужим
/// интеграциям; вживую не проверено — приложений на этом Маке нет).
///
/// Правило то же, что у Claude: агента не ломать. Но у этих двух пустой stdout — не «ничего не решаю»: Cursor в хуках
/// разрешений считает неразборчивый ответ отказом, Antigravity — любой сбой хука. Поэтому на каждом пути выхода
/// печатается нейтральный JSON (`neutralOutput`), а решение острова его заменяет.
enum IDEHook {
    static func isIDE(_ event: String) -> Bool { event.hasPrefix("cursor-") || event.hasPrefix("antigravity-") }

    static func eventName(_ event: String) -> String {
        if event.hasPrefix("cursor-") { return String(event.dropFirst("cursor-".count)) }
        if event.hasPrefix("antigravity-") { return String(event.dropFirst("antigravity-".count)) }
        return event
    }

    static func json(_ o: [String: Any]) -> Data? { try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]) }

    /// «Ничего не решаю». Cursor: в хуках разрешений `permission: allow` (так пропускает «чужие» команды пример
    /// block-git.sh из документации; своё окно подтверждения и allowlist Cursor применяет сам), в beforeSubmitPrompt —
    /// `continue: true`, прочим — `{}`. Antigravity: PreToolUse `allow` = «к следующему хуку / политике по умолчанию»,
    /// Stop — любое решение, кроме `continue`, разрешает остановку.
    static func neutralOutput(event: String) -> Data? {
        let name = eventName(event)
        if event.hasPrefix("cursor-") {
            switch name {
            case "beforeShellExecution", "beforeMCPExecution", "preToolUse", "beforeReadFile": return json(["permission": "allow"])
            case "beforeSubmitPrompt": return json(["continue": true])
            default: return Data("{}".utf8)
            }
        }
        if event.hasPrefix("antigravity-") {
            // Проверено вживую на Antigravity 2.39.0 (фидбэк 10.12): в PreToolUse `{"decision":"allow"}` — явный обход
            // встроенного подтверждения (команды с BypassSandbox: true проходят молча), `{}` — отказ, а пустой stdout
            // с кодом 0 — настоящее «ничего не решаю»: работает штатная политика Antigravity. Поэтому здесь — nil.
            switch name {
            case "PreToolUse": return nil
            case "Stop": return json(["decision": "allow"])   // любое решение, кроме continue, разрешает остановку
            default: return Data("{}".utf8)
            }
        }
        return nil
    }

    /// Ответ острова → stdout. nil — оставить нейтральный ответ (решение `pass`: в острове не спрашиваем).
    /// `ask` («ответить в приложении») — Cursor/Antigravity спросят сами; у Cursor с 2.4.21 `ask` из хука, по отзывам,
    /// работает как deny (2.x) или allow (3.x) — это их ошибка, мы передаём намерение как есть.
    static func decisionOutput(event: String, reply: Data, requestId: String) -> Data? {
        guard let r = (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any],
              r["id"] as? String == requestId, let d = r["decision"] as? String else { return nil }
        let reason = (r["message"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        if event.hasPrefix("cursor-") {
            switch d {
            case "allow": return json(["permission": "allow"])
            case "deny":
                return json(["permission": "deny",
                             "user_message": "Отклонено в SimpleIsland" + (reason.map { ": " + $0 } ?? ""),
                             "agent_message": "The user denied this action in SimpleIsland" + (reason.map { ": " + $0 } ?? ".")])
            case "ask": return json(["permission": "ask"])
            default: return nil
            }
        }
        switch d {
        // В схеме PreToolUse только allow / deny / ask / force_ask (agy-customizations/docs/hooks.md); auto_approve
        // строгий protojson не принимает и уходит в fail-open.
        case "allow": return json(["decision": "allow"])
        case "deny": return json(["decision": "deny", "reason": reason ?? "The user denied this action in SimpleIsland"])
        case "ask": return json(["decision": "ask"])
        default: return nil
        }
    }

    // MARK: - stdin → строка протокола

    static func makeMessage(event: String, payload p: [String: Any]) -> [String: Any]? {
        event.hasPrefix("cursor-") ? cursorMessage(eventName(event), p) : antigravityMessage(eventName(event), p)
    }

    static func clip(_ s: String?, _ max: Int) -> String? {
        guard let s, !s.isEmpty else { return nil }
        return s.count > max ? String(s.prefix(max)) + "…" : s
    }

    /// Cursor: snake_case, общие поля conversation_id / workspace_roots / hook_event_name; session_id у sessionStart
    /// равен conversation_id. Событие берём из `hook_event_name`, иначе — из аргумента.
    static func cursorMessage(_ arg: String, _ p: [String: Any]) -> [String: Any]? {
        let name = (p["hook_event_name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? arg
        var m: [String: Any] = ["v": 1, "ts": Date().timeIntervalSince1970, "agent": "cursor"]
        func s(_ k: String) -> String? { (p[k] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        m["session"] = s("conversation_id") ?? s("session_id") ?? "cursor"
        let env = ProcessInfo.processInfo.environment
        m["cwd"] = s("cwd") ?? (p["workspace_roots"] as? [String])?.first ?? env["CURSOR_PROJECT_DIR"]
            ?? FileManager.default.currentDirectoryPath
        switch name {
        case "sessionStart":
            m["ev"] = "sessionstart"
            m["kind"] = s("composer_mode")
        case "sessionEnd":
            m["ev"] = "sessionend"
            m["kind"] = s("reason")
        case "beforeSubmitPrompt":
            m["ev"] = "userpromptsubmit"
            m["prompt"] = clip(s("prompt"), 300)
        case "beforeShellExecution":
            m["ev"] = "permission"
            m["tool"] = "Bash"
            var input: [String: Any] = ["command": clip(s("command"), 16000) ?? ""]
            if let c = s("cwd") { input["cwd"] = c }
            m["input"] = input
        case "beforeMCPExecution":
            m["ev"] = "permission"
            let server = s("mcp_server_name") ?? "mcp"
            m["tool"] = "mcp__" + server + "__" + (s("tool_name") ?? "tool")
            // tool_input у Cursor — строка с JSON параметров.
            if let raw = s("tool_input"), let d = raw.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) {
                m["input"] = HookClient.trimmed(o, depth: 0)
            } else if let o = p["tool_input"] as? [String: Any] {
                m["input"] = HookClient.trimmed(o, depth: 0)
            }
        case "afterFileEdit":
            m["ev"] = "pretooluse"
            m["tool"] = "Edit"
            var input: [String: Any] = ["file_path": s("file_path") ?? ""]
            if let e = (p["edits"] as? [[String: Any]])?.first {
                input["old_string"] = HookClient.trimmed(e["old_string"] ?? "", depth: 0)
                input["new_string"] = HookClient.trimmed(e["new_string"] ?? "", depth: 0)
            }
            m["input"] = input
        case "afterAgentResponse":
            m["ev"] = "agentresponse"
            m["lastMessage"] = clip(s("text"), 600)
        case "stop":
            switch s("status") ?? "completed" {
            case "error":
                m["ev"] = "stopfailure"
                m["message"] = "агент остановился с ошибкой"
            case "aborted":
                m["ev"] = "stop"
                m["kind"] = "aborted"
            default:
                m["ev"] = "stop"
            }
        default:
            return nil
        }
        return m
    }

    /// Antigravity: camelCase, общие поля conversationId / workspacePaths / cwd / lastUserInput / hookEventName.
    static func antigravityMessage(_ arg: String, _ p: [String: Any]) -> [String: Any]? {
        let name = (p["hookEventName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? arg
        var m: [String: Any] = ["v": 1, "ts": Date().timeIntervalSince1970, "agent": "antigravity"]
        func s(_ k: String) -> String? { (p[k] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        // Субагенты: conversationId у них свой, rootConversationId — родительский чат. Кладём под родителя, как в
        // Claude Code (agentId), их SessionStart/PreInvocation пропускаем, Stop — это subagentstop.
        let conv = s("conversationId")
        let root = s("rootConversationId")
        let isSubagent = conv != nil && root != nil && conv != root
        m["session"] = root ?? conv ?? "antigravity"
        if isSubagent { m["agentId"] = conv }
        // Хук запускается из ~/.gemini/config — текущий каталог процесса тут не проект. Без проекта: cwd "" и
        // workspacePaths [] (живой payload 2.39.0) → имя «Antigravity».
        m["cwd"] = (p["workspacePaths"] as? [String])?.first(where: { !$0.isEmpty }) ?? s("cwd") ?? "Antigravity"
        m["prompt"] = clip(s("lastUserInput"), 300)
        let call = p["toolCall"] as? [String: Any]
        let tool = call?["name"] as? String ?? ""
        let args = call?["args"] as? [String: Any] ?? [:]
        m["toolUseId"] = call?["id"] as? String
        if isSubagent && (name == "SessionStart" || name == "PreInvocation") { return nil }
        switch name {
        case "SessionStart":
            m["ev"] = "sessionstart"
        case "PreInvocation":
            m["ev"] = "thinking"
        case "PreToolUse":
            func a(_ keys: String...) -> String? { keys.lazy.compactMap { (args[$0] as? String).flatMap { $0.isEmpty ? nil : $0 } }.first }
            switch tool {
            case "ask_permission":
                // Агент сам просит разрешение (ответ — в Antigravity): «ждёт», без карточки.
                m["ev"] = "attention"
                let what = [a("Action", "action"), a("Target", "target")].compactMap { $0 }.joined(separator: " ")
                m["message"] = "просит разрешение" + (what.isEmpty ? "" : ": " + what) + (a("Reason", "reason").map { " — " + $0 } ?? "")
            case "ask_question":
                m["ev"] = "attention"
                let q = ((args["questions"] as? [[String: Any]])?.first?["question"] as? String) ?? a("Question", "question")
                m["message"] = "спрашивает" + (q.map { ": " + $0 } ?? "")
            case "run_command":
                // Остров спрашивает только про команды вне песочницы (BypassSandbox: true) — на них и Antigravity
                // спросил бы; обычные ls / git status идут мимо карточки.
                m["ev"] = (args["BypassSandbox"] as? Bool) == true ? "permission" : "pretooluse"
                let (t, input) = antigravityTool(tool, args)
                m["tool"] = t
                m["input"] = input
            default:
                m["ev"] = "pretooluse"
                let (t, input) = antigravityTool(tool, args)
                m["tool"] = t
                m["input"] = input
            }
        case "PostToolUse":
            let err = s("error")
            m["ev"] = err == nil ? "posttooluse" : "posttoolusefailure"
            m["message"] = clip(err, 600)
            if !tool.isEmpty { let (t, input) = antigravityTool(tool, args); m["tool"] = t; m["input"] = input }
        case "Stop":
            let reason = s("terminationReason") ?? ""
            if isSubagent {
                m["ev"] = "subagentstop"
            } else if let err = s("error") {
                m["ev"] = "stopfailure"
                m["message"] = clip(err, 600)
            } else if reason == "ERROR" || reason.uppercased().hasPrefix("MAX_") {
                m["ev"] = "stopfailure"
                m["message"] = reason == "ERROR" ? "ошибка агента" : "лимит: " + reason.lowercased()
            } else {
                m["ev"] = "stop"
                if reason == "USER_CANCELED" { m["kind"] = "aborted" }
            }
        default:
            return nil
        }
        return m
    }

    /// Инструменты Antigravity → имена, понятные превью острова (Bash/Read/Write/Edit/Grep/WebFetch). Аргументы у
    /// Antigravity в PascalCase (CommandLine, AbsolutePath, TargetFile…) — исходные сохраняем, свои ключи добавляем.
    /// Имена аргументов, кроме CommandLine, — по чужим интеграциям, не по документации.
    static func antigravityTool(_ name: String, _ args: [String: Any]) -> (String, Any) {
        var input = (HookClient.trimmed(args, depth: 0) as? [String: Any]) ?? [:]
        // toolSummary — короткое описание от самого Antigravity: заголовок карточки и строка активности.
        if let summary = (args["toolSummary"] as? String).flatMap({ $0.isEmpty ? nil : $0 }) { input["description"] = summary }
        func a(_ keys: String...) -> String? { keys.lazy.compactMap { (args[$0] as? String).flatMap { $0.isEmpty ? nil : $0 } }.first }
        let path = a("AbsolutePath", "TargetFile", "FilePath", "File", "Path", "path", "file_path")
        switch name {
        case "run_command":
            input["command"] = a("CommandLine", "command") ?? ""
            if let c = a("Cwd", "cwd") { input["cwd"] = c }
            return ("Bash", input)
        case "read_file", "view_file", "view_file_outline":
            input["file_path"] = path ?? ""
            return ("Read", input)
        case "write_file", "write_to_file":
            input["file_path"] = path ?? ""
            if let c = a("CodeContent", "Content", "content") { input["content"] = String(c.prefix(16000)) }
            return ("Write", input)
        case "edit_file", "replace_file_content", "multi_replace_file_content":
            input["file_path"] = path ?? ""
            // Живой 2.39.0: Path + Target/Replacement или Edits: [{Target, Replacement}]; старые имена — запасные.
            let first = (args["Edits"] as? [[String: Any]])?.first
            if let o = a("Target", "TargetContent", "old_string") ?? (first?["Target"] as? String) {
                input["old_string"] = String(o.prefix(16000))
            }
            if let n = a("Replacement", "ReplacementContent", "new_string") ?? (first?["Replacement"] as? String) {
                input["new_string"] = String(n.prefix(16000))
            }
            return ("Edit", input)
        case "grep_search", "find_by_name":
            input["pattern"] = a("Query", "Pattern", "query", "pattern") ?? ""
            return ("Grep", input)
        case "read_url_content":
            input["url"] = a("Url", "url") ?? ""
            return ("WebFetch", input)
        case "search_web":
            input["query"] = a("query", "Query") ?? ""
            return ("WebSearch", input)
        default:
            return (name, input)
        }
    }
}
