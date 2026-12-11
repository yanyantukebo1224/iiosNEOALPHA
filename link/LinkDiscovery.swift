import Combine
import Foundation
import Network
import UIKit

/// Roles for the two-device iios Link session.
enum LinkRole: String, Codable {
    case hmd
    case compute

    var peerRole: LinkRole { self == .hmd ? .compute : .hmd }
}

private struct LinkHello: Codable {
    let protocolVersion: Int
    let role: LinkRole
    let peerID: String
    let deviceName: String
}

/// Bonjour discovery and the first TCP control-channel handshake.
///
/// This is deliberately only the bootstrap layer. Tracking and encoded video
/// use separate transports; do not send either through this TCP connection.
@MainActor
final class LinkDiscovery: ObservableObject {
    static let serviceType = "_iios-link._tcp"
    static let protocolVersion = 1

    @Published private(set) var status = "Not started"
    @Published private(set) var connectedPeerName: String?

    let role: LinkRole

    private let peerID = UUID().uuidString.lowercased()
    private let queue = DispatchQueue(label: "dev.iios.link.network")
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var activeConnection: NWConnection?
    private var attemptedServices = Set<String>()
    private var receiveBuffer = Data()
    private var handshakeComplete = false

    init(role: LinkRole) {
        self.role = role
    }

    func start() {
        guard listener == nil, browser == nil else { return }
        status = "Searching for nearby iios devices…"

        do {
            let listener = try NWListener(using: .tcp, on: .any)
            listener.service = NWListener.Service(
                name: "iios-\(role.rawValue)-\(peerID.prefix(8))",
                type: Self.serviceType
            )
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in self?.accept(connection) }
            }
            listener.stateUpdateHandler = { [weak self] state in
                if case .failed(let error) = state {
                    Task { @MainActor in self?.status = "Listener error: \\(error)" }
                }
            }
            self.listener = listener
            listener.start(queue: queue)

            let browser = NWBrowser(
                for: .bonjour(type: Self.serviceType, domain: nil),
                using: .tcp
            )
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                let endpoints = results.compactMap { result -> (String, NWEndpoint)? in
                    guard case let .service(name, _, _, _) = result.endpoint else { return nil }
                    return (name, result.endpoint)
                }
                Task { @MainActor in self?.consider(endpoints) }
            }
            browser.stateUpdateHandler = { [weak self] state in
                if case .failed(let error) = state {
                    Task { @MainActor in self?.status = "Discovery error: \\(error)" }
                }
            }
            self.browser = browser
            browser.start(queue: queue)
        } catch {
            status = "Could not start iios Link: \\(error.localizedDescription)"
        }
    }

    func stop() {
        browser?.cancel()
        listener?.cancel()
        activeConnection?.cancel()
        browser = nil
        listener = nil
        activeConnection = nil
        attemptedServices.removeAll()
        receiveBuffer.removeAll()
        handshakeComplete = false
        connectedPeerName = nil
        status = "Stopped"
    }

    private func consider(_ services: [(String, NWEndpoint)]) {
        // Only the HMD initiates. The compute device advertises and accepts,
        // preventing simultaneous cross-connects when both browsers discover
        // each other at nearly the same time.
        guard role == .hmd, activeConnection == nil else { return }
        for (name, endpoint) in services.sorted(by: { $0.0 < $1.0 }) {
            let expectedPrefix = "iios-\(role.peerRole.rawValue)-"
            guard name.hasPrefix(expectedPrefix), attemptedServices.insert(name).inserted else {
                continue
            }
            status = "Connecting to \(name)…"
            attach(NWConnection(to: endpoint, using: .tcp))
            return
        }
    }

    private func accept(_ connection: NWConnection) {
        guard activeConnection == nil else {
            connection.cancel()
            return
        }
        attach(connection)
    }

    private func attach(_ connection: NWConnection) {
        guard activeConnection == nil else {
            connection.cancel()
            return
        }
        activeConnection = connection
        receiveBuffer.removeAll()
        handshakeComplete = false

        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let connection else { return }
            Task { @MainActor in
                guard let self, self.activeConnection === connection else { return }
                switch state {
                case .ready:
                    self.status = "Transport ready; checking peer…"
                    self.receiveHandshake(on: connection)
                    self.sendHello(on: connection)
                case .failed(let error):
                    self.status = "Connection failed: \\(error)"
                    self.activeConnection = nil
                    self.connectedPeerName = nil
                case .cancelled:
                    if !self.handshakeComplete {
                        self.status = "Connection closed"
                    }
                    self.activeConnection = nil
                    self.connectedPeerName = nil
                default:
                    break
                }
            }
        }
        connection.start(queue: queue)
    }

    private func sendHello(on connection: NWConnection) {
        let hello = LinkHello(
            protocolVersion: Self.protocolVersion,
            role: role,
            peerID: peerID,
            deviceName: UIDevice.current.name
        )
        guard let encoded = try? JSONEncoder().encode(hello) else { return }
        var framed = encoded
        framed.append(0x0A)
        connection.send(content: framed, completion: .contentProcessed { [weak self] error in
            if let error {
                Task { @MainActor in self?.status = "Handshake send failed: \\(error)" }
            }
        })
    }

    private func receiveHandshake(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) {
            [weak self, weak connection] data, _, isComplete, error in
            guard let connection else { return }
            Task { @MainActor in
                guard let self, self.activeConnection === connection else { return }
                if let data { self.receiveBuffer.append(data) }
                if let newline = self.receiveBuffer.firstIndex(of: 0x0A) {
                    let line = self.receiveBuffer[..<newline]
                    if let hello = try? JSONDecoder().decode(LinkHello.self, from: Data(line)),
                       hello.protocolVersion == Self.protocolVersion,
                       hello.role == self.role.peerRole,
                       hello.peerID != self.peerID {
                        self.handshakeComplete = true
                        self.connectedPeerName = hello.deviceName
                        self.status = "Connected to \(hello.deviceName)"
                    } else {
                        self.status = "Peer handshake rejected"
                        connection.cancel()
                    }
                    return
                }
                if error != nil || isComplete {
                    self.status = "Peer disconnected during handshake"
                    connection.cancel()
                    return
                }
                self.receiveHandshake(on: connection)
            }
        }
    }
}
