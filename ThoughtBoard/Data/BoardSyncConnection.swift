import Foundation
import Network
import Observation
import Security

/// 二维码只包含本机服务标识和随机密钥。凭据在两端分别保存在钥匙串。
struct BoardSyncPairing: Codable, Equatable, Sendable {
    let id: UUID
    let key: Data

    private static let prefix = "xiaoniantou-sync-v1:"
    static let serviceType = "_xiaoniantou._tcp"
    var serviceName: String { "Xiaoniantou-" + id.uuidString }

    static func create() throws -> Self {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw BoardSyncError.invalidPairing
        }
        return BoardSyncPairing(id: UUID(), key: Data(bytes))
    }

    func encodedCode() throws -> String {
        Self.prefix + (try JSONEncoder().encode(self)).base64EncodedString()
    }

    static func decode(_ code: String) throws -> Self {
        guard code.utf8.count <= 512, code.hasPrefix(prefix),
              let bytes = Data(base64Encoded: String(code.dropFirst(prefix.count))),
              let value = try? JSONDecoder().decode(Self.self, from: bytes), value.key.count == 32 else {
            throw BoardSyncError.invalidPairing
        }
        return value
    }

    private static func keychainQuery(host: Bool) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "app.local.c53a19.thoughtboard.lan-sync",
         kSecAttrAccount as String: host ? "host" : "phone"]
    }

    static func load(host: Bool) throws -> Self? {
        var query = keychainQuery(host: host)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data else { throw keychainError(status) }
        return try JSONDecoder().decode(Self.self, from: data)
    }

    func save(host: Bool) throws {
        let query = Self.keychainQuery(host: host)
        let data = try JSONEncoder().encode(self)
        let change = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, change as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw Self.keychainError(status) }
        var addition = query
        addition[kSecValueData as String] = data
#if os(iOS)
        addition[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
#endif
        let added = SecItemAdd(addition as CFDictionary, nil)
        guard added == errSecSuccess else { throw Self.keychainError(added) }
    }

    static func remove(host: Bool) throws {
        let status = SecItemDelete(keychainQuery(host: host) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw keychainError(status) }
    }

    private static func keychainError(_ status: OSStatus) -> NSError {
        NSError(domain: NSOSStatusErrorDomain, code: Int(status),
                userInfo: [NSLocalizedDescriptionKey: "暂时无法读取或保存配对凭据。"])
    }
}

/// 每条已认证连接只交换一个请求与一个回复，交给 WebSocket 处理消息边界。
@MainActor
enum BoardSyncTransport {
    private static let maximumMessage = 32 * 1024 * 1024
    private static let cipher = tls_ciphersuite_t(rawValue: 0x00A8)!

    private static func parameters(_ pairing: BoardSyncPairing) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        // Network.framework 的预共享密钥模式使用 TLS 1.2。拒绝协商到其他套件。
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_append_tls_ciphersuite(options, cipher)
        sec_protocol_options_set_peer_authentication_required(options, false)
        let key = pairing.key.withUnsafeBytes { DispatchData(bytes: $0) }
        let identity = Data(pairing.id.uuidString.utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(options, key as __DispatchData, identity as __DispatchData)
        let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        let socket = NWProtocolWebSocket.Options()
        socket.autoReplyPing = true
        socket.maximumMessageSize = maximumMessage
        parameters.defaultProtocolStack.applicationProtocols.insert(socket, at: 0)
        return parameters
    }

    static func listener(for pairing: BoardSyncPairing) throws -> NWListener {
        let listener = try NWListener(using: parameters(pairing))
        listener.service = NWListener.Service(name: pairing.serviceName, type: BoardSyncPairing.serviceType)
        return listener
    }

    static func connection(to pairing: BoardSyncPairing) -> NWConnection {
        let endpoint = NWEndpoint.service(name: pairing.serviceName, type: BoardSyncPairing.serviceType,
                                          domain: "local.", interface: nil)
        return NWConnection(to: endpoint, using: parameters(pairing))
    }

    /// Bonjour 只负责找到机器。通过配对密钥完成 TLS 认证之后才收发记录。
    static func authenticated(_ connection: NWConnection) -> Bool {
        guard let metadata = connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata else { return false }
        return sec_protocol_metadata_get_negotiated_tls_ciphersuite(metadata.securityProtocolMetadata) == cipher
    }

    static func send(_ payload: some Encodable, on connection: NWConnection,
                     completion: @escaping @Sendable (NWError?) -> Void) throws {
        let data = try JSONEncoder().encode(payload)
        guard data.count <= maximumMessage else { throw BoardSyncError.invalidSnapshot }
        let metadata = NWProtocolWebSocket.Metadata(opcode: .binary)
        let context = NWConnection.ContentContext(identifier: "thought-board-sync", metadata: [metadata])
        connection.send(content: data, contentContext: context, isComplete: true, completion: .contentProcessed(completion))
    }
}

@MainActor
@Observable
final class BoardSyncSession {
    let host: Bool
    let repository: BoardRepository
    private let persistsPairing: Bool
    private(set) var state = "尚未配对"
    private(set) var paired = false
    private(set) var lastSync: Date?
    private(set) var conflicts: [BoardSyncConflict] = []
    private(set) var remoteConflictCount = 0
    @ObservationIgnored private var pairing: BoardSyncPairing?
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var incoming: [UUID: NWConnection] = [:]
    @ObservationIgnored private var awaitingVersion = false
    @ObservationIgnored private var outgoing: NWConnection?
    private static let checkMac = "未能确认 Mac 版本，请检查连接或更新 Mac 版小念头。本机修改已保留。"
    @ObservationIgnored private var timeout: Task<Void, Never>?

    init(repository: BoardRepository, host: Bool, persistsPairing: Bool = true) {
        self.repository = repository
        self.host = host
        self.persistsPairing = persistsPairing
    }

    /// 比较已同步快照和本机提交，应用离线时写入的资料也能被发现。
    var hasPendingChanges: Bool {
        guard paired, !host, let ledger = try? repository.syncJournal(host: false) else { return false }
        return ledger.pending != nil || ledger.base != repository.syncSnapshot
    }

    func load() {
        guard !loaded else { return }
        loaded = true
        do {
            refreshStatus()
            if persistsPairing { pairing = try BoardSyncPairing.load(host: host) }
            paired = pairing != nil
            if let pairing {
                if host { try startListening(pairing) }
                else { state = "正在寻找 Mac" }
            }
        } catch { state = error.localizedDescription }
    }

    /// Mac 只有在用户开启配对之后才建立局域网监听。
    func pairingCode() throws -> String {
        guard host else { throw BoardSyncError.invalidPairing }
        let value = try pairing ?? BoardSyncPairing.create()
        if pairing == nil {
            if persistsPairing { try value.save(host: true) }
            pairing = value
            paired = true
        }
        if listener == nil { try startListening(value) }
        return try value.encodedCode()
    }

    func pairPhone(with code: String) throws {
        guard !host else { throw BoardSyncError.invalidPairing }
        let value = try BoardSyncPairing.decode(code)
        if let pairing, pairing != value { throw BoardSyncError.invalidPairing }
        if persistsPairing { try value.save(host: false) }
        pairing = value
        paired = true
        synchronize()
    }

    /// 关闭对应连接与持久凭据，已有项目、念头及未处理稿留在本机。
    func disconnect() throws {
        stopPhoneSync()
        listener?.cancel()
        listener = nil
        for connection in incoming.values { connection.cancel() }
        incoming.removeAll()
        if persistsPairing { try BoardSyncPairing.remove(host: host) }
        pairing = nil
        paired = false
        state = "尚未配对"
        try repository.forgetSyncPeer(host: host)
        refreshStatus()
    }

    /// 由前台定时器和同步入口调用，任意时刻只发送一条请求。
    /// 无变化时减少轮询。前台恢复和本地修改仍立即发起同步。
    private(set) var pollSeconds = 4

    func synchronize() {
        guard !host, outgoing == nil, let pairing, state != "两边已有资料，尚未合并" else { return }
        do {
            let request = try repository.preparePhoneSync()
            if request.base != request.phone { pollSeconds = 4 }
            let connection = BoardSyncTransport.connection(to: pairing)
            outgoing = connection
            if lastSync == nil { state = "正在寻找 Mac" }
            connection.stateUpdateHandler = { [weak self, weak connection] state in
                guard let connection else { return }
                Task { @MainActor in self?.phoneConnection(connection, entered: state, request: request) }
            }
            timeout = Task { [weak self, weak connection] in
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled, let self, let connection, self.outgoing === connection else { return }
                self.finishPhone(connection, state: "等待连接 Mac")
            }
            connection.start(queue: .main)
        } catch { state = error.localizedDescription }
    }

    func stopPhoneSync() {
        guard let outgoing else { return }
        finishPhone(outgoing, state: paired ? "等待连接 Mac" : "尚未配对")
    }

    func resolve(_ conflict: BoardSyncConflict, choice: BoardSyncConflict.Resolution) throws {
        try repository.resolveSyncConflict(conflict.id, host: host, choice: choice)
        refreshStatus()
        synchronize()
    }

    func refreshStatus() {
        do {
            let journal = try repository.syncJournal(host: host)
            conflicts = journal.conflicts
            remoteConflictCount = journal.remoteConflictCount
            if let saved = journal.lastSync { lastSync = max(saved, lastSync ?? saved) }
            else if !paired { lastSync = nil }
        } catch { state = error.localizedDescription }
    }

    private func startListening(_ pairing: BoardSyncPairing) throws {
        let listener = try BoardSyncTransport.listener(for: pairing)
        self.listener = listener
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            Task { @MainActor in
                guard let self, let listener, self.listener === listener else { return }
                switch state {
                case .ready: self.state = "等待 iPhone 同步"
                case .failed(let error): self.listener = nil; self.state = error.localizedDescription
                default: break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in
                guard let self else { connection.cancel(); return }
                self.accept(connection)
            }
        }
        listener.start(queue: .main)
    }

    private func accept(_ connection: NWConnection) {
        guard listener != nil, incoming.count < 8 else { connection.cancel(); return }
        let id = UUID()
        incoming[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self, let connection = self.incoming[id] else { return }
                switch state {
                case .ready:
                    guard BoardSyncTransport.authenticated(connection) else { self.closeIncoming(id); return }
                    connection.receiveMessage { [weak self] data, _, _, _ in
                        Task { @MainActor in self?.receiveHello(data, id: id) }
                    }
                case .failed, .cancelled: self.closeIncoming(id)
                default: break
                }
            }
        }
        connection.start(queue: .main)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            self?.closeIncoming(id)
        }
    }

    /// 老手机直接发送 v1 请求时只检查握手，不解码用户资料，也不写回执。
    private func receiveHello(_ data: Data?, id: UUID) {
        guard let connection = incoming[id], let data else { closeIncoming(id); return }
        do {
            try SyncHello.verify(data)
            try BoardSyncTransport.send(SyncHello(), on: connection) { _ in }
            connection.receiveMessage { [weak self] data, _, _, _ in
                Task { @MainActor in self?.receivePhone(data, id: id) }
            }
        } catch {
            state = "请更新 iPhone 版小念头后再同步。"
            closeIncoming(id)
        }
    }

    private func receivePhone(_ data: Data?, id: UUID) {
        guard let connection = incoming[id], let data else { closeIncoming(id); return }
        do {
            let request = try JSONDecoder().decode(BoardSyncRequest.self, from: data)
            let reply = try repository.acceptPhoneSync(request)
            try BoardSyncTransport.send(reply, on: connection) { [weak self] _ in
                Task { @MainActor in self?.closeIncoming(id) }
            }
            refreshStatus()
            state = reply.requiresEmptyLibrary ? "两边已有资料，尚未合并" : "iPhone 已连接"
            if !reply.requiresEmptyLibrary { lastSync = Date() }
        } catch {
            state = error.localizedDescription
            closeIncoming(id)
        }
    }

    private func closeIncoming(_ id: UUID) {
        incoming.removeValue(forKey: id)?.cancel()
    }

    private func phoneConnection(_ connection: NWConnection, entered: NWConnection.State, request: BoardSyncRequest) {
        guard outgoing === connection else { return }
        switch entered {
        case .ready:
            guard BoardSyncTransport.authenticated(connection) else {
                finishPhone(connection, state: "无法验证这台 Mac")
                return
            }
            awaitingVersion = true
            do {
                try BoardSyncTransport.send(SyncHello(), on: connection) { _ in }
                connection.receiveMessage { [weak self, weak connection] data, _, _, _ in
                    guard let connection else { return }
                    Task { @MainActor in self?.verifyHost(data, connection: connection, request: request) }
                }
            } catch { finishPhone(connection, state: error.localizedDescription) }
        case .failed, .cancelled: finishPhone(connection, state: "等待连接 Mac")
        default: break
        }
    }

    private func verifyHost(_ data: Data?, connection: NWConnection, request: BoardSyncRequest) {
        guard outgoing === connection else { return }
        do {
            try SyncHello.verify(data)
            awaitingVersion = false
        } catch {
            finishPhone(connection, state: Self.checkMac)
            return
        }
        do {
            try BoardSyncTransport.send(request, on: connection) { [weak self, weak connection] error in
                guard error != nil, let connection else { return }
                Task { @MainActor in self?.finishPhone(connection, state: "等待连接 Mac") }
            }
            connection.receiveMessage { [weak self, weak connection] data, _, _, _ in
                guard let connection else { return }
                Task { @MainActor in self?.receiveMac(data, connection: connection, request: request) }
            }
        } catch { finishPhone(connection, state: error.localizedDescription) }
    }

    private func receiveMac(_ data: Data?, connection: NWConnection, request: BoardSyncRequest) {
        guard outgoing === connection else { return }
        guard let data else { finishPhone(connection, state: "等待连接 Mac"); return }
        do {
            let reply = try JSONDecoder().decode(BoardSyncReply.self, from: data)
            guard reply.version == SyncHello.current else { throw BoardSyncError.wrongVersion }
            guard reply.id == request.id else { throw BoardSyncError.invalidSnapshot }
            if reply.requiresEmptyLibrary {
                finishPhone(connection, state: "两边已有资料，尚未合并")
                return
            }
            try repository.applyPhoneSync(reply, for: request)
            let idle = request.base == request.phone && request.phone == reply.board
            pollSeconds = idle ? min(12, pollSeconds + 4) : 4
            lastSync = .now
            refreshStatus()
            finishPhone(connection, state: "已连接 Mac")
        } catch { finishPhone(connection, state: error.localizedDescription) }
    }

    private func finishPhone(_ connection: NWConnection, state: String) {
        guard outgoing === connection else { return }
        outgoing = nil
        timeout?.cancel()
        timeout = nil
        connection.cancel()
        if state != "已连接 Mac" { pollSeconds = 4 }
        self.state = awaitingVersion ? Self.checkMac : state
        awaitingVersion = false
    }
}
