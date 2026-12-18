import Foundation
import Network
import Security

// MARK: - Messaggio

/// Un’email letta dal formato originale: mittente, oggetto, HTML e foto allegate.
struct MailMessage {
    private(set) var sender = ""
    private(set) var subject = ""
    private(set) var html = ""
    private(set) var text = ""
    private var inline: [String: String] = [:]

    init(_ data: Data) {
        read(Part(data), depth: 0)
        // Le foto dentro l’email stessa si richiamano per nome.
        for (name, source) in inline { html = html.replacingOccurrences(of: "cid:" + name, with: source) }
    }

    /// Il dominio del negozio. Se l’email è stata inoltrata vale il mittente originale, scritto nel testo.
    var host: String {
        let personal = #/(?i)@(?:[\w-]+\.)*(?:gmail|googlemail|icloud|me|mac|hotmail|outlook|live|msn|yahoo|libero|virgilio|alice|tiscali|tim|fastwebnet|proton|protonmail|pec)\.\w+/#
        let address = #/[\w.+-]+@([\w-]+(?:\.[\w-]+)+)/#
        if sender.firstMatch(of: personal) == nil, let match = sender.firstMatch(of: address) { return String(match.1) }
        let body = text + " " + html.prefix(60_000).replacing(#/<[^>]*>/#, with: " ").replacingOccurrences(of: "&lt;", with: "<")
        let shop = body.matches(of: address).first { $0.0.firstMatch(of: personal) == nil && $0.0.firstMatch(of: #/\.(?:png|jpe?g|gif)$/#) == nil }
        return shop.map { String($0.1) } ?? ""
    }

    private mutating func read(_ part: Part, depth: Int) {
        guard depth < 12 else { return }
        if depth == 0 {
            sender = Self.decoded(part.headers["from"] ?? "")
            subject = Self.decoded(part.headers["subject"] ?? "")
        }
        let type = part.type
        if type.hasPrefix("multipart/"), let boundary = part.parameter("boundary", in: "content-type") {
            for child in part.children(boundary) { read(child, depth: depth + 1) }
        } else if type == "message/rfc822" {
            let forwarded = MailMessage(part.content)
            html += forwarded.html
            text += "\n" + forwarded.sender + "\n" + forwarded.text
        } else if type == "text/html" { html += part.string }
        else if type == "text/plain" { text += part.string }
        else if type.hasPrefix("image/"), let name = part.headers["content-id"]?.trimmingCharacters(in: CharacterSet(charactersIn: "<> ")), part.content.count > 2000 {
            inline[name] = "data:\(type);base64," + part.content.base64EncodedString()
        }
    }

    /// Intestazioni scritte come `=?UTF-8?Q?Il_tuo_ordine?=`.
    static func decoded(_ header: String) -> String {
        header.replacing(#/\?=\s+=\?/#, with: "?==?").replacing(#/=\?([^?]+)\?([BbQq])\?([^?]*)\?=/#) { match in
            let bytes = match.2.lowercased() == "b" ? Data(base64Encoded: String(match.3), options: .ignoreUnknownCharacters) ?? Data()
                : quoted(Data(match.3.replacingOccurrences(of: "_", with: " ").utf8))
            return string(bytes, charset: String(match.1))
        }
    }

    fileprivate static func string(_ data: Data, charset: String?) -> String {
        if let charset, !["utf-8", "us-ascii"].contains(charset.lowercased()) {
            let encoding = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
            if encoding != kCFStringEncodingInvalidId,
               let text = String(data: data, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding))) { return text }
        }
        return String(decoding: data, as: UTF8.self)
    }

    fileprivate static func quoted(_ data: Data) -> Data {
        func digit(_ byte: UInt8) -> UInt8? {
            switch byte {
            case 48...57: byte - 48
            case 65...70: byte - 55
            case 97...102: byte - 87
            default: nil
            }
        }
        let bytes = [UInt8](data)
        var result = Data(capacity: bytes.count), i = 0
        while i < bytes.count {
            guard bytes[i] == 61 else { result.append(bytes[i]); i += 1; continue }
            if i + 2 < bytes.count, let high = digit(bytes[i + 1]), let low = digit(bytes[i + 2]) { result.append(high << 4 | low); i += 3 }
            else if i + 1 < bytes.count, bytes[i + 1] == 10 { i += 2 }
            else if i + 2 < bytes.count, bytes[i + 1] == 13, bytes[i + 2] == 10 { i += 3 }
            else { result.append(61); i += 1 }
        }
        return result
    }

    private struct Part {
        var headers: [String: String] = [:]
        var body = Data()

        init(_ data: Data) {
            let data = Data(data)
            let windows = data.range(of: Data("\r\n\r\n".utf8)), unix = data.range(of: Data("\n\n".utf8))
            let gap = [windows, unix].compactMap { $0 }.min { $0.lowerBound < $1.lowerBound }
            // Una parte può cominciare subito con il contenuto, senza intestazioni.
            let bare = data.first == 10 || data.starts(with: Data("\r\n".utf8))
            let head = bare ? Data() : data[..<(gap?.lowerBound ?? data.endIndex)]
            body = bare ? data : gap.map { Data(data[$0.upperBound...]) } ?? Data()
            var name = ""
            for line in String(decoding: head, as: UTF8.self).split(omittingEmptySubsequences: true, whereSeparator: \.isNewline) {
                if line.first == " " || line.first == "\t" { headers[name]? += " " + line.trimmingCharacters(in: .whitespaces) }
                else if let colon = line.firstIndex(of: ":") {
                    name = line[..<colon].lowercased()
                    if headers[name] == nil { headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces) } else { name = "" }
                }
            }
        }

        var type: String { (headers["content-type"] ?? "text/plain").prefix { $0 != ";" }.trimmingCharacters(in: .whitespaces).lowercased() }

        func parameter(_ name: String, in header: String) -> String? {
            guard let value = headers[header], let start = value.range(of: name + "=", options: .caseInsensitive) else { return nil }
            let rest = value[start.upperBound...]
            if rest.first == "\"" { return String(rest.dropFirst().prefix { $0 != "\"" }) }
            return String(rest.prefix { $0 != ";" && !$0.isWhitespace })
        }

        var content: Data {
            switch headers["content-transfer-encoding"]?.trimmingCharacters(in: .whitespaces).lowercased() {
            case "base64": Data(base64Encoded: body, options: .ignoreUnknownCharacters) ?? Data()
            case "quoted-printable": MailMessage.quoted(body)
            default: body
            }
        }
        var string: String { MailMessage.string(content, charset: parameter("charset", in: "content-type")) }

        func children(_ boundary: String) -> [Part] {
            let mark = Data("--\(boundary)".utf8)
            var parts: [Part] = [], cursor = body.startIndex, opened: Data.Index?
            while let next = body.range(of: mark, in: cursor..<body.endIndex) {
                if let opened { parts.append(Part(body[opened..<next.lowerBound])) }
                cursor = next.upperBound
                if body[cursor...].starts(with: Data("--".utf8)) { return parts }
                opened = body[cursor...].firstIndex(of: 10).map { body.index(after: $0) } ?? body.endIndex
                cursor = opened!
            }
            if let opened, opened < body.endIndex { parts.append(Part(body[opened...])) }
            return parts
        }
    }
}

// MARK: - Accesso

/// Indirizzo e password per le app di Google, custoditi nel Portachiavi di questo iPhone e mai copiati altrove.
struct MailAccount: Equatable {
    var address: String
    var password: String

    private static let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "it.ward.guardaroba.gmail"]

    static func saved() -> MailAccount? {
        var found: CFTypeRef?
        let request = query.merging([kSecReturnData: true, kSecReturnAttributes: true]) { $1 }
        guard SecItemCopyMatching(request as CFDictionary, &found) == errSecSuccess, let item = found as? [CFString: Any],
              let address = item[kSecAttrAccount] as? String, let secret = item[kSecValueData] as? Data else { return nil }
        return MailAccount(address: address, password: String(decoding: secret, as: UTF8.self))
    }

    @discardableResult func save() -> Bool {
        Self.forget()
        let item = Self.query.merging([kSecAttrAccount: address, kSecValueData: Data(password.utf8),
                                       kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func forget() { SecItemDelete(query as CFDictionary) }
}

// MARK: - Casella

enum MailError: Error { case refused, unreachable, unexpected }

/// Il minimo del protocollo IMAP per cercare e leggere. La casella si apre in sola lettura: WARD. non può modificare, inviare o cancellare niente.
actor Mailbox {
    struct Reply {
        var lines: [String] = []
        var literals: [Data] = []
    }

    private let connection: NWConnection
    private var buffer = Data()
    private var count = 0

    init(host: NWEndpoint.Host = "imap.gmail.com", port: NWEndpoint.Port = 993, using parameters: NWParameters = .tls) {
        connection = NWConnection(host: host, port: port, using: parameters)
    }

    func open(_ account: MailAccount) async throws {
        try await start()
        _ = try await line()
        do { _ = try await send("LOGIN \(Self.quoted(account.address)) \(Self.quoted(account.password))") }
        catch MailError.unexpected { throw MailError.refused }
        // Il nome della cartella cambia con la lingua dell’account: si riconosce dall’attributo.
        let folders = try await send("LIST \"\" \"*\"").lines
        let all = folders.first { $0.localizedCaseInsensitiveContains("\\All") }.flatMap { $0.firstMatch(of: #/("(?:[^"\\]|\\.)*")\s*$/#) }.map { String($0.1) }
        _ = try await send("EXAMINE \(all ?? "INBOX")")
    }

    /// Le email d’ordine più recenti, anche inoltrate, dalla più nuova.
    func orders(days: Int = 365, limit: Int = 80) async throws -> [Int] {
        let words = ["ordine", "ordini", "order", "acquisto", "acquisti", "purchase", "spedito", "spedizione", "shipped"].map { "subject:\($0)" }
        let search = "newer_than:\(days)d -in:chats -in:sent (category:purchases OR \(words.joined(separator: " OR ")))"
        // Un inoltro a se stessi è anche tra gli inviati.
        let forwarded = "newer_than:\(days)d from:me to:me (\(words.joined(separator: " OR ")))"
        var found = Set<Int>()
        for query in [search, forwarded] {
            for line in try await send("UID SEARCH X-GM-RAW \(Self.quoted(query))").lines where line.uppercased().hasPrefix("* SEARCH") {
                found.formUnion(line.split(separator: " ").compactMap { Int($0) })
            }
        }
        return Array(found.sorted(by: >).prefix(limit))
    }

    func message(_ id: Int) async throws -> MailMessage? {
        // PEEK lascia l’email come non letta. Oltre 4 MB ci sono solo allegati.
        try await send("UID FETCH \(id) (BODY.PEEK[]<0.4000000>)").literals.max { $0.count < $1.count }.map { MailMessage($0) }
    }

    func close() {
        connection.cancel()
    }

    private static func quoted(_ text: String) -> String {
        "\"" + text.filter { !$0.isNewline }.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private func send(_ command: String) async throws -> Reply {
        count += 1
        let tag = "W\(count)"
        try await write("\(tag) \(command)\r\n")
        var reply = Reply()
        while true {
            var text = try await line()
            while let match = text.firstMatch(of: #/\{(\d+)\}$/#), let size = Int(match.1) {
                guard size < 30_000_000 else { throw MailError.unexpected }
                reply.literals.append(try await take(size))
                text.removeSubrange(match.range)
                text += try await line()
            }
            guard text.hasPrefix(tag + " ") else { reply.lines.append(text); continue }
            guard text.dropFirst(tag.count + 1).uppercased().hasPrefix("OK") else { throw MailError.unexpected }
            return reply
        }
    }

    private func start() async throws {
        let connection = connection
        // Se la rete non risponde si rinuncia, invece di restare in attesa.
        let timeout = Task { try await Task.sleep(for: .seconds(20)); connection.cancel() }
        defer { timeout.cancel() }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: connection.stateUpdateHandler = nil; done.resume()
                case .failed, .cancelled, .waiting: connection.stateUpdateHandler = nil; connection.cancel(); done.resume(throwing: MailError.unreachable)
                default: break
                }
            }
            connection.start(queue: .global(qos: .userInitiated))
        }
    }

    private func write(_ text: String) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            connection.send(content: Data(text.utf8), completion: .contentProcessed { error in
                if error == nil { done.resume() } else { done.resume(throwing: MailError.unreachable) }
            })
        }
    }

    private func line() async throws -> String {
        var searched = 0
        while true {
            if let end = buffer[(buffer.startIndex + searched)...].range(of: Data("\r\n".utf8)) {
                let text = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
                buffer = Data(buffer[end.upperBound...])
                return text
            }
            searched = max(0, buffer.count - 1)
            try await receive()
        }
    }

    private func take(_ size: Int) async throws -> Data {
        while buffer.count < size { try await receive() }
        let data = Data(buffer.prefix(size))
        buffer = Data(buffer.dropFirst(size))
        return data
    }

    private func receive() async throws {
        let connection = connection
        let timeout = Task { try await Task.sleep(for: .seconds(45)); connection.cancel() }
        defer { timeout.cancel() }
        let data = try await withCheckedThrowingContinuation { (done: CheckedContinuation<Data, any Error>) in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { data, _, _, error in
                if let data, !data.isEmpty, error == nil { done.resume(returning: data) }
                else { done.resume(throwing: MailError.unreachable) }
            }
        }
        buffer.append(data)
    }
}

/// Dalle email agli articoli comprati.
@MainActor enum OrderMail {
    static func purchases(in message: MailMessage, with page: SealedPage) async -> [Purchase] {
        guard !message.html.isEmpty else { return [] }
        return PurchaseReader.purchases(from: await page.products(in: message.html), store: message.host, keepingLinks: false)
    }
}
