import AppKit
import Foundation

/// Приложения-IDE с агентами (Cursor, Google Antigravity): где лежат, как поднять окно нужной папки.
/// Bundle id и имена .app — по открытым источникам (docs/RESEARCH.md «Cursor и Antigravity»), вживую на этом Маке
/// не проверены: ни одного из приложений здесь нет (10.12.2026). Поэтому ищем по нескольким признакам.
enum IDEApps {
    struct App: Sendable {
        var title: String
        var bundleIds: [String]
        var appNames: [String]
    }

    static let cursor = App(title: "Cursor", bundleIds: ["com.todesktop.230313mzl4w4u92"], appNames: ["Cursor.app"])
    static let antigravity = App(title: "Antigravity", bundleIds: ["com.google.antigravity", "com.google.Antigravity"],
                                 appNames: ["Antigravity.app", "Google Antigravity.app"])

    static func app(for agent: AgentKind) -> App? {
        switch agent {
        case .cursor: return cursor
        case .antigravity: return antigravity
        default: return nil
        }
    }

    /// Путь к .app: по bundle id (LaunchServices), иначе по имени в /Applications и ~/Applications.
    /// `hint` — bundle id из окружения хука (`__CFBundleIdentifier` процесса, запустившего хук).
    static func locate(_ app: App, hint: String? = nil, home: URL = URL(fileURLWithPath: NSHomeDirectory())) -> URL? {
        let ws = NSWorkspace.shared
        for id in ([hint].compactMap { $0 } + app.bundleIds) {
            if let u = ws.urlForApplication(withBundleIdentifier: id) { return u }
        }
        let dirs = [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
        for d in dirs {
            for n in app.appNames {
                let u = d.appendingPathComponent(n)
                if FileManager.default.fileExists(atPath: u.path) { return u }
            }
        }
        return nil
    }

    /// Терминалы: их bundle id в окружении хука значит «агент — CLI в терминале», а не IDE.
    static let terminalBundles: Set<String> = ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty",
                                               "dev.warp.Warp-Stable", "com.github.wez.wezterm", "net.kovidgoyal.kitty",
                                               "io.alacritty"]

    static func isInstalled(_ app: App) -> Bool { locate(app) != nil }

    /// Поднять приложение агента и открыть в нём папку проекта (форки VS Code переводят фокус на уже открытое окно
    /// этой папки). Возвращает false, если приложение не найдено.
    @MainActor
    @discardableResult
    static func open(_ agent: AgentKind, workspace: String?, hint: String?) -> Bool {
        guard let app = app(for: agent) else { return false }
        // Подсказка из окружения хука годится, только если это не терминал (агент мог быть CLI в iTerm).
        let usableHint = hint.flatMap { h in app.bundleIds.contains(h) || !terminalBundles.contains(h) ? h : nil }
        guard let url = locate(app, hint: usableHint) else { return false }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        if let w = workspace, !w.isEmpty, FileManager.default.fileExists(atPath: w) {
            NSWorkspace.shared.open([URL(fileURLWithPath: w, isDirectory: true)], withApplicationAt: url, configuration: cfg)
        } else {
            NSWorkspace.shared.openApplication(at: url, configuration: cfg)
        }
        return true
    }
}
