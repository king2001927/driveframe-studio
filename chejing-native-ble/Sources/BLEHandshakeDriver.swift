import Foundation

// Runtime seam for an owner-authorized native provisioning provider.
// No JavaScript route can install materials or begin authentication.
final class BLEHandshakeDriver {
    typealias A = BLEOfflineAuth0921
    enum Failure: Error { case missingSession, transportChanged }
    private var session: A.Session?
    private var scope: A.Scope?
    private var connection: UUID?
    private var timer: Timer?
    private(set) var phase = "authorizationRequired"
    var onState: ((String) -> Void)?
    var onFailure: (() -> Void)?

    // The provider MUST verify ownership, VIN, installation binding, format and
    // validity before calling. Caller owns the GATT connection on the main queue.
    func beginVerified(material: A.Material, scope: A.Scope, connection: UUID) throws {
        dispatchPrecondition(condition: .onQueue(.main))
        invalidate()
        let next = try A.Session(material: material, scope: scope, connectionID: connection)
        self.session = next; self.scope = scope; self.connection = connection
        phase = "awaitingVersion"; onState?(phase)
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self, let session = self.session, let scope = self.scope,
                  let connection = self.connection else { return }
            do { _ = try session.checkValidity(connectionID: connection, scope: scope) }
            catch { self.fail() }
        }
    }
    // Return nil while there is no lawful provider/session. In this state there
    // are no authentication responses or speculative GATT writes.
    func receive(flags: UInt8, bytes: Data, connection: UUID,
                 send: (UInt8, Data) throws -> Void) throws {
        dispatchPrecondition(condition: .onQueue(.main))
        guard let session, let scope else { return }
        do {
            guard self.connection == connection else { throw Failure.transportChanged }
            let step = try session.receive(A.Frame(flags: flags, bytes: bytes), connectionID: connection, scope: scope)
            try send(step.outgoing.flags, step.outgoing.bytes)
            if step.observation.handshakeAccepted {
                // Correctly stop the handshake deadline at its boundary. Clock
                // signing / initialization is a separate, currently missing layer.
                timer?.invalidate(); timer = nil
                session.invalidate(); self.session = nil; self.scope = nil; self.connection = nil
                phase = "signedTimeRequired"
            } else {
                switch step.observation.phase {
                case .awaitingVersion: phase = "awaitingVersion"
                case .awaitingReader: phase = "awaitingReader"
                case .awaitingPeerProof: phase = "awaitingPeerProof"
                case .awaitingPeerAcceptance: phase = "awaitingPeerAcceptance"
                case .peerProofAccepted: phase = "signedTimeRequired"
                case .invalidated: phase = "invalidated"
                }
            }
            onState?(phase)
        } catch { fail(); throw error }
    }
    private func fail() { invalidate(); phase = "invalidated"; onState?(phase); onFailure?() }
    func invalidate() {
        timer?.invalidate(); timer = nil
        session?.invalidate(); session = nil; scope = nil; connection = nil
        phase = "authorizationRequired"
    }
    deinit { timer?.invalidate(); session?.invalidate() }
}
