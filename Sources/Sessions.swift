import Foundation

struct AgentSession: Codable, Identifiable {
    let id: String
    let agent: String
    let state: String
    let folder: String?
    let updated: Date
    var activity: String? = nil
    var project: String? = nil
    var task: String? = nil
    var parentID: String? = nil
    var parentTitle: String? = nil
    var nickname: String? = nil

    var key: String { "\(agent):\(id)" }
    var parentKey: String? { parentID.map { "\(agent):\($0)" } }
    var title: String {
        if parentID != nil { return nickname ?? "Subagente" }
        return project ?? task ?? nickname ?? "Projeto sem nome"
    }

    var active: Bool { state == "Em andamento" }
}

struct AgentDisplayRow: Identifiable {
    let id: String
    let session: AgentSession?
    let title: String
    let depth: Int

    static func grouped(_ sessions: [AgentSession]) -> [Self] {
        let keys = Set(sessions.map(\.key))
        let children = Dictionary(grouping: sessions.filter { $0.parentKey != nil }) { $0.parentKey ?? "" }
        var rows: [Self] = []
        var visited: Set<String> = []
        var externalParents: Set<String> = []

        func append(_ session: AgentSession, depth: Int) {
            guard visited.insert(session.key).inserted else { return }
            rows.append(Self(id: session.key, session: session, title: session.title, depth: depth))
            for child in children[session.key] ?? [] { append(child, depth: depth + 1) }
        }

        for session in sessions where session.parentKey == nil { append(session, depth: 0) }
        for session in sessions {
            guard let parent = session.parentKey, !keys.contains(parent),
                  externalParents.insert(parent).inserted else { continue }
            let title = (children[parent] ?? []).compactMap(\.parentTitle).first ?? "Agente principal · \(session.agent)"
            rows.append(Self(id: "parent:" + parent, session: nil, title: title, depth: 0))
            for child in children[parent] ?? [] { append(child, depth: 1) }
        }
        for session in sessions { append(session, depth: 0) }
        return rows
    }
}

enum Sessions {
    private static let home = FileManager.default.homeDirectoryForCurrentUser
    private static let files = FileManager.default

    static func scan() -> [AgentSession] {
        let labels = octoLabels()
        let running = (codex() + antigravity()).filter(\.active).map { session in
            var named = session
            let label = labels[session.id.lowercased()]
            named.project = session.project ?? label?.project ?? projectName(folder: session.folder) ?? label?.name
            return named
        }
        return Dictionary(running.map { ("\($0.agent):\($0.id)", $0) }, uniquingKeysWith: {
            $0.updated > $1.updated ? $0 : $1
        }).values.sorted { $0.updated > $1.updated }
    }

    private static func directory(_ path: URL) -> [URL] {
        (try? files.contentsOfDirectory(at: path, includingPropertiesForKeys: [.contentModificationDateKey],
                                        options: [.skipsHiddenFiles])) ?? []
    }

    private static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    private static func json(_ data: Data?) -> [String: Any]? {
        guard let data else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private struct OctoLabel: Decodable {
        let conversation_id: String?
        let name: String?
        let project: String?

        private enum CodingKeys: String, CodingKey { case conversation_id, name, project }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            conversation_id = try? values.decode(String.self, forKey: .conversation_id)
            name = try? values.decode(String.self, forKey: .name)
            project = try? values.decode(String.self, forKey: .project)
        }
    }

    private static func octoLabels() -> [String: OctoLabel] {
        let path = home.appendingPathComponent("Library/Application Support/Octo/agents")
        return Dictionary(directory(path).compactMap { url in
            guard let data = try? Data(contentsOf: url.appendingPathComponent("agent.json")),
                  let label = try? JSONDecoder().decode(OctoLabel.self, from: data),
                  let id = label.conversation_id?.lowercased(), !id.isEmpty else { return nil }
            return (id, label)
        }, uniquingKeysWith: { first, _ in first })
    }

    private static func projectName(folder: String?) -> String? {
        guard let folder, folder.hasPrefix("/") else { return nil }
        let url = URL(fileURLWithPath: folder, isDirectory: true).standardizedFileURL
        guard url.path != home.path, url.path != "/" else { return nil }
        let projects = home.appendingPathComponent("Projects")
        if url.pathComponents.starts(with: projects.pathComponents),
           url.pathComponents.count > projects.pathComponents.count {
            return url.pathComponents[projects.pathComponents.count]
        }
        var parent = url
        while parent.path != "/" && parent.path != home.path {
            if files.fileExists(atPath: parent.appendingPathComponent(".git").path) { return parent.lastPathComponent }
            parent.deleteLastPathComponent()
        }
        return url.lastPathComponent
    }

    private struct CodexRow: Decodable {
        let id: String
        let cwd: String
        let updated: Double
        let status: String?
        let activity: String?
        let project: String?
        let task: String?
        let parent_id: String?
        let parent_title: String?
        let nickname: String?
    }

    private static func codex() -> [AgentSession] {
        let root = home.appendingPathComponent(".codex")
        let history = root.appendingPathComponent("thread_history_1.sqlite").absoluteString + "?mode=ro"
        let uri = history.replacingOccurrences(of: "'", with: "''")
        let sql = """
            ATTACH DATABASE '\(uri)' AS history;
            WITH recent AS (
                SELECT id, cwd, updated_at, project_id, agent_nickname, attached_thread_parent_id, source,
                       coalesce(nullif(name, ''), nullif(title, '')) AS task
                FROM threads WHERE archived = 0
                ORDER BY updated_at DESC LIMIT 50
            ), linked AS (
                SELECT r.*, coalesce(nullif(r.attached_thread_parent_id, ''), e.parent_thread_id,
                  CASE WHEN json_valid(r.source) THEN json_extract(r.source, '$.subagent.thread_spawn.parent_thread_id') END
                ) AS parent_id
                FROM recent AS r LEFT JOIN thread_spawn_edges AS e ON e.child_thread_id = r.id
            )
            SELECT r.id, r.cwd, r.updated_at AS updated, turn.status, p.name AS project,
                substr(r.task, 1, 140) AS task, r.parent_id, nullif(r.agent_nickname, '') AS nickname,
                substr(coalesce(nullif(parent.name, ''), nullif(parent.title, '')), 1, 140) AS parent_title,
                (SELECT item.item_type FROM history.thread_items AS item
                 WHERE item.thread_id = r.id AND item.turn_id = turn.turn_id
                    AND item.item_type IN ('commandExecution','fileChange','mcpToolCall',
                        'webSearch','subAgentActivity','collabAgentToolCall')
                 ORDER BY item.rollout_ordinal DESC LIMIT 1) AS activity
            FROM linked AS r
            LEFT JOIN projects AS p ON p.id = r.project_id
            LEFT JOIN threads AS parent ON parent.id = r.parent_id
            LEFT JOIN history.thread_turns AS turn ON turn.thread_id = r.id AND turn.turn_id =
                (SELECT t.turn_id FROM history.thread_turns AS t WHERE t.thread_id = r.id
                 ORDER BY t.rollout_ordinal DESC LIMIT 1);
            """
        let snapshot: [CodexRow] = query(root.appendingPathComponent("state_5.sqlite"), sql)
        guard !snapshot.isEmpty else { return codexLogs() }
        let fallback = Dictionary((snapshot.contains { $0.status == nil } ? codexLogs() : []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return snapshot.map { row in
            if row.status == nil, let legacy = fallback[row.id] { return legacy }
            let updated = Date(timeIntervalSince1970: row.updated)
            let state: String
            switch row.status {
            case "inProgress":
                state = Date().timeIntervalSince(updated) < 300 ? "Em andamento" : "Sem atividade recente"
            case "completed": state = "Concluída"
            case "interrupted": state = "Interrompida"
            case "failed": state = "Falhou"
            default: state = "Registrada"
            }
            let activity: String?
            switch row.activity {
            case "commandExecution": activity = "Comando no terminal"
            case "fileChange": activity = "Alteração de arquivos"
            case "mcpToolCall": activity = "Uso de ferramenta"
            case "webSearch": activity = "Pesquisa na web"
            case "subAgentActivity", "collabAgentToolCall": activity = "Colaboração entre agentes"
            default: activity = nil
            }
            return AgentSession(id: row.id, agent: "Codex", state: state, folder: row.cwd.isEmpty ? nil : row.cwd,
                                updated: updated, activity: activity, project: row.project, task: row.task,
                                parentID: row.parent_id, parentTitle: row.parent_title, nickname: row.nickname)
        }
    }

    private static func codexLogs() -> [AgentSession] {
        let root = home.appendingPathComponent(".codex/sessions")
        let days = directory(root).sorted { $0.path > $1.path }.prefix(2)
            .flatMap { directory($0).sorted { $0.path > $1.path }.prefix(2) }
            .flatMap { directory($0) }
            .sorted { $0.path > $1.path }
            .prefix(7)
        let logs = days.flatMap(directory).filter { $0.pathExtension == "jsonl" }
        return logs.sorted { modified($0) > modified($1) }.prefix(16).compactMap { url in
            guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            guard let header = try? handle.read(upToCount: 65_536),
                  let line = header.split(separator: 10).first,
                  let meta = json(Data(line))?["payload"] as? [String: Any],
                  let id = meta["id"] as? String else { return nil }
            let updated = modified(url)
            let end = (try? handle.seekToEnd()) ?? 0
            let offset = end > 524_288 ? end - 524_288 : 0
            try? handle.seek(toOffset: offset)
            let tail = (try? handle.read(upToCount: 524_288)) ?? Data()
            var state = "Sem estado recente"
            for raw in tail.split(separator: 10).reversed() {
                guard let event = json(Data(raw)), event["type"] as? String == "event_msg",
                      let payload = event["payload"] as? [String: Any],
                      let kind = payload["type"] as? String else { continue }
                if kind == "task_started" {
                    state = Date().timeIntervalSince(updated) < 300 ? "Em andamento" : "Sem atividade recente"
                } else if kind == "task_complete" {
                    state = "Concluída"
                } else if kind == "turn_aborted" {
                    state = "Interrompida"
                } else { continue }
                break
            }
            let source = meta["source"] as? [String: Any]
            let subagent = source?["subagent"] as? [String: Any]
            let spawn = subagent?["thread_spawn"] as? [String: Any]
            return AgentSession(id: id, agent: "Codex", state: state, folder: meta["cwd"] as? String,
                                updated: updated, parentID: spawn?["parent_thread_id"] as? String,
                                nickname: spawn?["agent_nickname"] as? String)
        }
    }

    private static func run(_ binary: String, _ arguments: [String]) -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    private static func query<Row: Decodable>(_ database: URL, _ sql: String) -> [Row] {
        guard files.isReadableFile(atPath: database.path) else { return [] }
        let options = ["-batch", "-init", "/dev/null", "-readonly", "-json"]
        let output = run("/usr/bin/sqlite3", options + [database.path, sql])
        if let rows = try? JSONDecoder().decode([Row].self, from: Data(output.utf8)) { return rows }
        guard !files.fileExists(atPath: database.path + "-wal") else { return [] }
        let checkpoint = run("/usr/bin/sqlite3", options + [database.absoluteString + "?immutable=1", sql])
        return (try? JSONDecoder().decode([Row].self, from: Data(checkpoint.utf8))) ?? []
    }

    private struct AntigravityRow: Decodable {
        let conversation_id: String
        let workspace_uris: String
        let updated: Double
        let task: String?
        let parent_id: String?
        let parent_title: String?
        let nickname: String?
    }

    private static func antigravity() -> [AgentSession] {
        let sql = """
            SELECT c.conversation_id, coalesce(nullif(nullif(c.workspace_uris, '[]'), ''), p.workspace_uris, '[]') AS workspace_uris,
                   unixepoch(c.last_modified_time) AS updated,
                   substr(nullif(c.title, ''), 1, 140) AS task,
                   nullif(c.parent_conversation_id, '') AS parent_id,
                   substr(nullif(p.title, ''), 1, 140) AS parent_title, nullif(c.agent_name, '') AS nickname
            FROM conversation_summaries AS c
            LEFT JOIN conversation_summaries AS p ON p.conversation_id = c.parent_conversation_id
            WHERE c.killed = 0 AND unixepoch(c.last_modified_time) > 0
                AND c.status IN ('CASCADE_RUN_STATUS_RUNNING','CASCADE_RUN_STATUS_BUSY')
            ORDER BY c.last_modified_time DESC LIMIT 50;
            """
        return ["antigravity-cli", "antigravity", "antigravity-ide"].flatMap { name -> [AgentSession] in
            let root = home.appendingPathComponent(".gemini").appendingPathComponent(name)
            let rows: [AntigravityRow] = query(root.appendingPathComponent("conversation_summaries.db"), sql)
            return rows.map { row in
                let uris = (try? JSONDecoder().decode([String].self, from: Data(row.workspace_uris.utf8))) ?? []
                let folder = uris.compactMap(URL.init(string:)).first(where: \.isFileURL)?.path
                return AgentSession(id: row.conversation_id, agent: "Antigravity", state: "Em andamento",
                                    folder: folder, updated: Date(timeIntervalSince1970: row.updated), task: row.task,
                                    parentID: row.parent_id, parentTitle: row.parent_title, nickname: row.nickname)
            }
        }
    }
}
