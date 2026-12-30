import AppKit
import Combine
import Network

// Optional loopback-only Streamable HTTP endpoint. It uses the same intent router
// and confirmation flow as the app.
@MainActor
final class LocalMCPServer: ObservableObject {
    static let shared = LocalMCPServer()
    static let endpoint = "http://127.0.0.1:18765/mcp"
    @Published private(set) var running = false
    @Published private(set) var token = ""
    @Published private(set) var status = ""
    private var listener: NWListener?
    private var router: IntentRouter?
    private var integrations: LocalIntegrations?
    private var task: Task<Void, Never>?
    private var taskID = ""
    private var taskResult = ""
    private var taskState = "idle"

    func configure(router: IntentRouter, integrations: LocalIntegrations) {
        self.router = router
        self.integrations = integrations
    }

    func start() {
        guard listener == nil else { return }
        do {
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: 18765)
            let server = try NWListener(using: parameters)
            token = UUID().uuidString + UUID().uuidString
            server.newConnectionHandler = { [weak self] connection in
                MCPHTTPConnection(connection: connection) { request, reply in
                    Task { @MainActor in
                        guard let self else { reply(503, Data()); return }
                        await self.handle(request, reply: reply)
                    }
                }.start()
            }
            server.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self else { return }
                    switch state {
                    case .ready: self.running = true; self.status = "Local MCP चालू है।"
                    case .failed(let error):
                        self.status = error.localizedDescription
                        self.stop()
                    default: break
                    }
                }
            }
            listener = server
            server.start(queue: .global(qos: .utility))
        } catch { status = error.localizedDescription }
    }

    func stop() {
        listener?.cancel(); listener = nil
        task?.cancel(); task = nil
        if taskState == "running" { taskState = "cancelled" }
        running = false
        token = ""
    }

    func copyConnection() {
        guard running else { return }
        let config: [String: Any] = ["url": Self.endpoint, "headers": ["Authorization": "Bearer " + token]]
        guard let data = try? JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted]),
              let string = String(data: data, encoding: .utf8) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }

    private func approve(_ title: String, _ detail: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = String(detail.prefix(2500))
        alert.addButton(withTitle: "Allow Once")
        alert.addButton(withTitle: "Cancel")
        AgentSession.shared.confirming = true
        defer { AgentSession.shared.confirming = false }
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func handle(_ request: MCPRequest, reply: (Int, Data) -> Void) async {
        guard running, request.path == "/mcp", request.method == "POST",
              request.headers["authorization"] == "Bearer " + token,
              request.headers["origin"] == nil,
              ["127.0.0.1:18765", "localhost:18765"].contains(request.headers["host"] ?? "") else {
            reply(403, Data()); return
        }
        guard let json = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any],
              let method = json["method"] as? String else { reply(400, Data()); return }
        guard let id = json["id"] else { reply(202, Data()); return }
        func result(_ value: [String: Any]) {
            let data = (try? JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, "result": value])) ?? Data()
            reply(200, data)
        }
        func error(_ code: Int, _ message: String) {
            let data = (try? JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])) ?? Data()
            reply(200, data)
        }
        func content(_ text: String, failed: Bool = false) {
            result(["content": [["type": "text", "text": text]], "isError": failed])
        }
        let params = json["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize":
            let requested = params["protocolVersion"] as? String ?? ""
            let version = ["2024-11-05", "2025-03-26", "2025-06-18"].contains(requested) ? requested : "2025-03-26"
            result(["protocolVersion": version, "capabilities": ["tools": [:] as [String: Any]],
                    "serverInfo": ["name": "MacPulse Local", "version": "1.0"]])
        case "ping": result([:])
        case "tools/list":
            func tool(_ name: String, _ description: String, _ properties: [String: Any] = [:], _ required: [String] = []) -> [String: Any] {
                ["name": name, "description": description,
                 "inputSchema": ["type": "object", "properties": properties, "required": required]]
            }
            let string: [String: Any] = ["type": "string"]
            result(["tools": [
                tool("macpulse_observe", "Capture the current screen with local user consent."),
                tool("macpulse_run_task", "Ask MacPulse to perform a task. Requires local user approval.", ["request": string], ["request"]),
                tool("macpulse_task_status", "Read the current task status."),
                tool("macpulse_stop", "Stop the current MCP task.")
            ]])
        case "tools/call":
            let name = params["name"] as? String ?? ""
            let args = params["arguments"] as? [String: Any] ?? [:]
            switch name {
            case "macpulse_observe":
                guard let integrations, approve("MCP को स्क्रीन भेजें?", "Connected local client को पूरी वर्तमान स्क्रीन मिलेगी।") else {
                    content("Screen access cancelled.", failed: true); return
                }
                do {
                    let image = try await integrations.captureImage(excludingSelf: true).image
                    guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
                    result(["content": [["type": "image", "mimeType": "image/png", "data": png.base64EncodedString()]]])
                } catch { content(error.localizedDescription, failed: true) }
            case "macpulse_run_task":
                guard let router, let text = args["request"] as? String, !text.isEmpty, text.count <= 4000,
                      taskState != "running", !AgentSession.shared.active else { content("Task unavailable or invalid.", failed: true); return }
                guard approve("MCP task चलाएँ?", text) else { content("Task cancelled.", failed: true); return }
                taskID = UUID().uuidString
                let id = taskID
                taskState = "running"; taskResult = ""
                task = Task { @MainActor in
                    do {
                        let response = try await router.route(text)
                        guard taskID == id else { return }
                        if Task.isCancelled { taskState = "cancelled" }
                        else { taskResult = response.userMessage; taskState = "done" }
                    } catch {
                        guard taskID == id else { return }
                        taskState = Task.isCancelled ? "cancelled" : "error"
                        taskResult = error.localizedDescription
                    }
                }
                content(taskID)
            case "macpulse_task_status": content("\(taskState)\n\(taskResult)")
            case "macpulse_stop":
                task?.cancel()
                if taskState == "running" { taskState = "cancelled" }
                content("Stop requested.")
            default: content("Unknown tool.", failed: true)
            }
        default: error(-32601, "Method not found")
        }
    }
}

private struct MCPRequest {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data
}

private final class MCPHTTPConnection {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "MacPulse.MCP.connection")
    private let handler: (MCPRequest, @escaping (Int, Data) -> Void) -> Void
    private var buffer = Data()
    private var received = false
    init(connection: NWConnection, handler: @escaping (MCPRequest, @escaping (Int, Data) -> Void) -> Void) {
        self.connection = connection; self.handler = handler
    }
    func start() {
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 15) { [self] in if !received { connection.cancel() } }
        receive()
    }
    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [self] data, _, complete, error in
            if let data { buffer.append(data) }
            guard buffer.count <= 262144, error == nil else { connection.cancel(); return }
            let separator = Data([13, 10, 13, 10])
            if let range = buffer.range(of: separator),
               let header = String(data: buffer[..<range.lowerBound], encoding: .utf8) {
                let lines = header.components(separatedBy: "\r\n")
                let first = (lines.first ?? "").split(separator: " ")
                guard first.count >= 2 else { connection.cancel(); return }
                var headers: [String: String] = [:]
                for line in lines.dropFirst() {
                    let parts = line.split(separator: ":", maxSplits: 1)
                    if parts.count == 2 { headers[parts[0].lowercased()] = parts[1].trimmingCharacters(in: .whitespaces) }
                }
                guard headers["transfer-encoding"] == nil, let length = Int(headers["content-length"] ?? "0"),
                      length >= 0, length <= 250000 else { connection.cancel(); return }
                let offset = range.upperBound
                if buffer.count >= offset + length {
                    received = true
                    let request = MCPRequest(method: String(first[0]), path: String(first[1]), headers: headers,
                                             body: Data(buffer[offset..<(offset + length)]))
                    handler(request) { [self] status, body in
                        let phrase = status == 200 ? "OK" : status == 202 ? "Accepted" : "Error"
                        var response = Data("HTTP/1.1 \(status) \(phrase)\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
                        response.append(body)
                        connection.send(content: response, completion: .contentProcessed { [self] _ in connection.cancel() })
                    }
                    return
                }
            }
            if complete { connection.cancel() } else { receive() }
        }
    }
}
