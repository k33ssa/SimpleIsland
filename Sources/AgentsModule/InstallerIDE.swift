import Foundation

/// Подключение хуков Cursor (`~/.cursor/hooks.json`) и Google Antigravity (`~/.gemini/config/hooks.json`).
/// Те же правила, что у Claude Code: резервная копия, идемпотентно, свои записи помечены `#simpleisland`, чужие
/// не трогаем, неразборчивый файл не правим. Форматы и источники — docs/RESEARCH.md «Cursor и Antigravity».
extension Installer {
    // MARK: - Cursor

    /// События Cursor → таймаут (с). Синхронны по сути только beforeShellExecution/beforeMCPExecution: на них остров
    /// может спросить разрешение (если включено в настройках), остальные отвечают сразу. preToolUse/beforeReadFile не
    /// подписываем: это хуки разрешений, и любой сбой ответа в них Cursor считает отказом.
    static let cursorEvents: [(name: String, timeout: Int)] = [
        ("sessionStart", 5), ("sessionEnd", 5), ("beforeSubmitPrompt", 5), ("beforeShellExecution", 60),
        ("beforeMCPExecution", 60), ("afterFileEdit", 5), ("afterAgentResponse", 5), ("stop", 5),
    ]

    static func cursorHooks(home: URL) -> URL { home.appendingPathComponent(".cursor/hooks.json") }

    static func cursorCommand(bin: String, event: String) -> String {
        "\(shellQuote(bin)) --hook cursor-\(event) \(marker)"
    }

    static func cursorHandler(bin: String, event e: (name: String, timeout: Int)) -> OJSON {
        .object([("command", .string(cursorCommand(bin: bin, event: e.name))), ("timeout", .number(String(e.timeout)))])
    }

    /// Cursor есть: каталог ~/.cursor (его создают и приложение, и cursor-agent) или само приложение.
    static func cursorPresent(home: URL, appInstalled: Bool?) -> Bool {
        FileManager.default.fileExists(atPath: home.appendingPathComponent(".cursor").path)
            || (appInstalled ?? IDEApps.isInstalled(IDEApps.cursor))
    }

    /// Наши обработчики Cursor: (событие, запись).
    static func cursorOurs(_ root: OJSON) -> [(String, OJSON)] {
        guard case .object(let hooks)? = root["hooks"] else { return [] }
        var out: [(String, OJSON)] = []
        for (event, v) in hooks { for h in v.array ?? [] where isOurs(h["command"]?.string) { out.append((event, h)) } }
        return out
    }

    static func cursorStatus(home: URL, bin: String, appInstalled: Bool? = nil) -> Status {
        let url = cursorHooks(home: home)
        guard let data = try? Data(contentsOf: url) else {
            return cursorPresent(home: home, appInstalled: appInstalled) ? .notInstalled
                : .unavailable("Cursor не найден (нет ~/.cursor и Cursor.app)")
        }
        guard let root = try? OJSON.parse(data), root.isObject else { return .unavailable("~/.cursor/hooks.json не разобрать — не трогаю") }
        let ours = cursorOurs(root)
        if ours.isEmpty { return .notInstalled }
        func exact(_ b: String) -> Bool {
            ours.count == cursorEvents.count && cursorEvents.allSatisfy { e in
                ours.contains { $0.0 == e.name && $0.1 == cursorHandler(bin: b, event: e) }
            }
        }
        if exact(bin) { return .installed }
        let bins = Set(ours.compactMap { $0.1["command"]?.string.flatMap(binary(ofCommand:)) })
        if bins.count == 1, let other = bins.first, other != bin, exact(other) { return .otherPath(other) }
        return .outdated
    }

    /// Убрать наши записи из `hooks`; событие удаляется, только если опустело из-за нас.
    static func cursorStripping(_ root: OJSON) -> OJSON {
        guard case .object(let hooks)? = root["hooks"] else { return root }
        var next: [(String, OJSON)] = []
        for (event, v) in hooks {
            guard case .array(let list) = v else { next.append((event, v)); continue }
            let left = list.filter { !isOurs($0["command"]?.string) }
            if left.count != list.count && left.isEmpty { continue }
            next.append((event, .array(left)))
        }
        var r = root
        r["hooks"] = .object(next)
        return r
    }

    static func installCursor(home: URL, bin: String, appInstalled: Bool? = nil, now: Date = Date()) throws -> Outcome {
        guard cursorPresent(home: home, appInstalled: appInstalled) else {
            throw Failure(description: "Cursor не найден (нет ~/.cursor и Cursor.app) — сначала установи и запусти Cursor")
        }
        let url = cursorHooks(home: home)
        let original = try? Data(contentsOf: url)
        var root: OJSON = .object([("version", .number("1")), ("hooks", .object([]))])
        if let original, !original.isEmpty {
            guard let r = try? OJSON.parse(original), r.isObject else {
                throw Failure(description: "~/.cursor/hooks.json не разобрать — не трогаю, поправь файл вручную")
            }
            root = r
        }
        if let h = root["hooks"], !h.isObject { throw Failure(description: "в hooks.json поле hooks — не объект, не трогаю") }
        var next = cursorStripping(root)
        if next["version"] == nil { next["version"] = .number("1") }
        var hooks = next["hooks"] ?? .object([])
        for e in cursorEvents {
            guard hooks[e.name] == nil || hooks[e.name]?.array != nil else {
                throw Failure(description: "в hooks.json событие \(e.name) — не список, не трогаю")
            }
            var list = hooks[e.name]?.array ?? []
            list.append(cursorHandler(bin: bin, event: e))
            hooks[e.name] = .array(list)
        }
        next["hooks"] = hooks
        if next == root { return Outcome(changed: false, backup: nil, message: "Cursor уже подключён") }
        let backup = try write(next.serialized() + "\n", to: url, original: original, now: now)
        return Outcome(changed: true, backup: backup, message: "Cursor подключён: \(cursorEvents.count) хуков (перезапусти Cursor)")
    }

    static func uninstallCursor(home: URL, now: Date = Date()) throws -> Outcome {
        let url = cursorHooks(home: home)
        guard let original = try? Data(contentsOf: url) else { return Outcome(changed: false, backup: nil, message: "нечего отключать") }
        guard let root = try? OJSON.parse(original), root.isObject else { throw Failure(description: "~/.cursor/hooks.json не разобрать — не трогаю") }
        guard !cursorOurs(root).isEmpty else { return Outcome(changed: false, backup: nil, message: "хуков SimpleIsland нет") }
        let next = cursorStripping(root)
        let backup = try write(next.serialized() + "\n", to: url, original: original, now: now)
        return Outcome(changed: true, backup: backup, message: "Cursor отключён, чужие хуки на месте")
    }

    // MARK: - Google Antigravity

    /// Имя нашего хука: в hooks.json Antigravity верхний уровень — именованные хуки {"имя": {"Событие": [...]}}.
    static let antigravityHookName = "simpleisland"

    /// Событие → (таймаут, с matcher или плоский список). PreToolUse ждёт острова, если включено «спрашивать».
    static let antigravityEvents: [(name: String, timeout: Int, matcher: Bool)] = [
        ("SessionStart", 5, false), ("PreInvocation", 5, false), ("PreToolUse", 60, true), ("PostToolUse", 5, true),
        ("Stop", 5, false),
    ]

    static func antigravityHooks(home: URL) -> URL { home.appendingPathComponent(".gemini/config/hooks.json") }

    /// Ответ «ничего не решаю» на случай, если бинаря нет: Antigravity считает упавший хук отказом (fail-closed),
    /// поэтому команда сама подставляет нейтральный ответ. PreToolUse — пустой stdout (`|| true`): `{"decision":
    /// "allow"}` там обходит встроенное подтверждение, `{}` — отказ (проверено вживую на 2.39.0, 10.12).
    static func antigravityNeutral(_ event: String) -> String? {
        switch event {
        case "PreToolUse": return nil
        case "Stop": return #"{"decision":"allow"}"#
        default: return "{}"
        }
    }

    static func antigravityCommand(bin: String, event: String) -> String {
        guard let neutral = antigravityNeutral(event) else { return "\(shellQuote(bin)) --hook antigravity-\(event) || true \(marker)" }
        return "\(shellQuote(bin)) --hook antigravity-\(event) || printf '%s\\n' '\(neutral)' \(marker)"
    }

    static func antigravityHookObject(bin: String) -> OJSON {
        var fields: [(String, OJSON)] = []
        for e in antigravityEvents {
            let h: OJSON = .object([("type", .string("command")), ("command", .string(antigravityCommand(bin: bin, event: e.name))),
                                    ("timeout", .number(String(e.timeout)))])
            fields.append((e.name, .array([e.matcher ? .object([("matcher", .string("*")), ("hooks", .array([h]))]) : h])))
        }
        return .object(fields)
    }

    /// Antigravity есть: каталог данных приложения/CLI/IDE-расширения, уже существующий hooks.json или само приложение.
    static func antigravityPresent(home: URL, appInstalled: Bool?) -> Bool {
        let g = home.appendingPathComponent(".gemini")
        let dirs = ["antigravity", "antigravity-cli", "antigravity-ide", "config/hooks.json"]
        return dirs.contains { FileManager.default.fileExists(atPath: g.appendingPathComponent($0).path) }
            || (appInstalled ?? IDEApps.isInstalled(IDEApps.antigravity))
    }

    static func antigravityStatus(home: URL, bin: String, appInstalled: Bool? = nil) -> Status {
        let url = antigravityHooks(home: home)
        guard let data = try? Data(contentsOf: url) else {
            return antigravityPresent(home: home, appInstalled: appInstalled) ? .notInstalled
                : .unavailable("Antigravity не найден (нет ~/.gemini/antigravity* и приложения)")
        }
        guard let root = try? OJSON.parse(data), root.isObject else {
            return .unavailable("~/.gemini/config/hooks.json не разобрать — не трогаю")
        }
        guard let ours = root[antigravityHookName] else { return .notInstalled }
        if ours == antigravityHookObject(bin: bin) { return .installed }
        // Первый наш обработчик — путь к бинарю: если весь объект совпадает для него — другая копия.
        var bins = Set<String>()
        if case .object(let evs) = ours {
            for (_, v) in evs {
                for e in v.array ?? [] {
                    for h in (e["hooks"]?.array ?? [e]) { if let c = h["command"]?.string, let b = binary(ofCommand: c) { bins.insert(b) } }
                }
            }
        }
        if bins.count == 1, let other = bins.first, other != bin, ours == antigravityHookObject(bin: other) { return .otherPath(other) }
        return .outdated
    }

    static func installAntigravity(home: URL, bin: String, appInstalled: Bool? = nil, now: Date = Date()) throws -> Outcome {
        guard antigravityPresent(home: home, appInstalled: appInstalled) else {
            throw Failure(description: "Antigravity не найден — сначала установи и запусти Antigravity")
        }
        let url = antigravityHooks(home: home)
        let original = try? Data(contentsOf: url)
        var root: OJSON = .object([])
        if let original, !original.isEmpty {
            guard let r = try? OJSON.parse(original), r.isObject else {
                throw Failure(description: "~/.gemini/config/hooks.json не разобрать — не трогаю, поправь файл вручную")
            }
            root = r
        }
        if let existing = root[antigravityHookName], !existing.isObject {
            throw Failure(description: "в hooks.json ключ \(antigravityHookName) чужого вида — не трогаю")
        }
        var next = root
        next[antigravityHookName] = antigravityHookObject(bin: bin)
        if next == root { return Outcome(changed: false, backup: nil, message: "Antigravity уже подключён") }
        let backup = try write(next.serialized() + "\n", to: url, original: original, now: now)
        return Outcome(changed: true, backup: backup, message: "Antigravity подключён (перезапусти Antigravity)")
    }

    static func uninstallAntigravity(home: URL, now: Date = Date()) throws -> Outcome {
        let url = antigravityHooks(home: home)
        guard let original = try? Data(contentsOf: url) else { return Outcome(changed: false, backup: nil, message: "нечего отключать") }
        guard let root = try? OJSON.parse(original), root.isObject else {
            throw Failure(description: "~/.gemini/config/hooks.json не разобрать — не трогаю")
        }
        guard root[antigravityHookName] != nil else { return Outcome(changed: false, backup: nil, message: "хука SimpleIsland нет") }
        var next = root
        next[antigravityHookName] = nil
        let backup = try write(next.serialized() + "\n", to: url, original: original, now: now)
        return Outcome(changed: true, backup: backup, message: "Antigravity отключён, чужие хуки на месте")
    }
}
