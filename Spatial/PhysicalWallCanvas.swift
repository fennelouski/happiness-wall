#if os(visionOS)
import ARKit
import Observation
import QuartzCore
import RealityKit
import SwiftUI
import simd

// The board is the same real SwiftUI note UI in both preview and anchored modes.
@MainActor
struct PhysicalWallCanvas<Board: View>: View {
    private let board: Board
    @State private var placement = PhysicalWallPlacement()

    init(@ViewBuilder content: () -> Board) { self.board = content() }

    var body: some View {
        let pose = placement.transform
        RealityView { content, attachments in
            if let wall = attachments.entity(for: "physical-wall-board") {
                wall.transform = Transform(matrix: pose)
                content.add(wall)
            }
        } update: { _, attachments in
            attachments.entity(for: "physical-wall-board")?.transform = Transform(matrix: pose)
        } attachments: {
            Attachment(id: "physical-wall-board") {
                VStack(alignment: .leading, spacing: 8) {
                    board
                    if !placement.demo {
                        HStack(spacing: 18) {
                            if let label = placement.actionLabel {
                                Button {
                                    Task { await placement.advance() }
                                } label: {
                                    Text(label)
                                        .font(.system(.headline, design: .serif))
                                        .padding(.horizontal, 12)
                                        .frame(minHeight: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                            if let status = placement.statusLabel {
                                Text(status).font(.system(.subheadline, design: .serif))
                            }
                        }.foregroundStyle(.white)
                    }
                }
            }
        }
        .task { await placement.restore() }
        .onDisappear { placement.stop() }
    }
}

@Observable @MainActor
private final class PhysicalWallPlacement {
    private enum Status { case preview, starting, aim, noWall, saving, anchored, locating, unavailable, failed }
    private static let preferenceKey = "happinessWall.localPhysicalWallAnchorID.v1"
    private static let previewTransform = simd_float4x4(
        SIMD4<Float>(1, 0, 0, 0), SIMD4<Float>(0, 1, 0, 0),
        SIMD4<Float>(0, 0, 1, 0), SIMD4<Float>(0, 1.48, -2.1, 1)
    )
    let demo = ProcessInfo.processInfo.arguments.contains("--demo-wall")
    @ObservationIgnored private var session: ARKitSession?
    @ObservationIgnored private var planes: PlaneDetectionProvider?
    @ObservationIgnored private var world: WorldTrackingProvider?
    @ObservationIgnored private var tracking: Task<Void, Never>?
    @ObservationIgnored private var authorization: Task<Void, Never>?
    @ObservationIgnored private var pending: UUID?
    @ObservationIgnored private var lastPendingPose: simd_float4x4?
    @ObservationIgnored private var generation = UUID()
    private var savedID: UUID?
    private var status: Status = .preview
    private(set) var transform = PhysicalWallPlacement.previewTransform

    var actionLabel: LocalizedStringKey? {
        switch status {
        case .preview, .failed: return "Pin to a wall"
        case .aim, .noWall: return "Place on this wall"
        case .anchored, .locating: return "Unpin wall"
        case .starting, .saving, .unavailable: return nil
        }
    }

    var statusLabel: LocalizedStringKey? {
        switch status {
        case .aim: return "Face a clear wall, then place your notes."
        case .noWall: return "No suitable wall in view. Try another spot."
        case .locating: return "Looking for your saved wall…"
        case .unavailable: return "Physical wall placement is unavailable."
        case .failed: return "Could not place the wall. Try again."
        case .preview, .starting, .saving, .anchored: return nil
        }
    }

    func restore() async {
        guard !demo,
              let stored = UserDefaults.standard.string(forKey: Self.preferenceKey),
              let id = UUID(uuidString: stored) else { return }
        savedID = id
        await start(ask: false)
    }

    func advance() async {
        switch status {
        case .preview, .failed: await start(ask: true)
        case .aim, .noWall: await pin()
        case .anchored, .locating: await forget()
        case .starting, .saving, .unavailable: break
        }
    }

    private func start(ask: Bool) async {
        guard !demo, session == nil else { return }
        // Simulator and unsupported hardware immediately retain the room-relative preview.
        guard PlaneDetectionProvider.isSupported, WorldTrackingProvider.isSupported else {
            status = .unavailable
            return
        }
        let candidate = ARKitSession()
        let epoch = UUID()
        generation = epoch
        status = .starting
        session = candidate
        let existing = await candidate.queryAuthorization(for: [.worldSensing])
        guard generation == epoch else { return }
        let permission: [ARKitSession.AuthorizationType: ARKitSession.AuthorizationStatus]
        if existing[.worldSensing] == .allowed || !ask {
            permission = existing
        } else {
            permission = await candidate.requestAuthorization(for: [.worldSensing])
        }
        guard generation == epoch else { return }
        guard permission[.worldSensing] == .allowed else {
            stop()
            status = ask ? .unavailable : .preview
            return
        }
        let vertical = PlaneDetectionProvider(alignments: [.vertical])
        let tracker = WorldTrackingProvider()
        planes = vertical
        world = tracker
        do {
            try await candidate.run([vertical, tracker])
        } catch {
            guard generation == epoch else { return }
            stop()
            status = .failed
            return
        }
        guard generation == epoch else { candidate.stop(); return }
        status = savedID == nil ? .aim : .locating
        tracking = Task { [weak self] in
            for await update in tracker.anchorUpdates {
                if Task.isCancelled { break }
                self?.apply(update, epoch: epoch)
            }
        }
        authorization = Task { [weak self] in
            for await event in candidate.events {
                guard !Task.isCancelled, let self, generation == epoch else { break }
                if case .authorizationChanged(let type, let permission) = event,
                   type == .worldSensing, permission != .allowed {
                    stop()
                    status = .unavailable
                    break
                }
                if case .dataProviderStateChanged(_, let newState, let error) = event,
                   newState == .stopped, error != nil {
                    stop()
                    status = .failed
                    break
                }
            }
        }
    }

    private func pin() async {
        guard let world, let planes else { return }
        guard let device = world.queryDeviceAnchor(atTimestamp: CACurrentMediaTime()),
              device.isTracked,
              let pose = closestWall(planes.allAnchors, head: device.originFromAnchorTransform) else {
            status = .noWall
            return
        }
        let epoch = generation
        let old = savedID
        let anchor = WorldAnchor(originFromAnchorTransform: pose)
        status = .saving
        pending = anchor.id
        lastPendingPose = nil
        do {
            try await world.addAnchor(anchor)
        } catch {
            guard generation == epoch else { return }
            pending = nil
            lastPendingPose = nil
            status = .noWall
            return
        }
        guard generation == epoch else {
            try? await world.removeAnchor(forID: anchor.id)
            return
        }
        savedID = anchor.id
        UserDefaults.standard.set(anchor.id.uuidString, forKey: Self.preferenceKey)
        pending = nil
        // Updates can arrive before addAnchor's completion. Prefer the tracked transform.
        transform = lastPendingPose ?? pose
        lastPendingPose = nil
        status = .anchored
        if let old, old != anchor.id { try? await world.removeAnchor(forID: old) }
    }

    private func apply(_ update: AnchorUpdate<WorldAnchor>, epoch: UUID) {
        guard generation == epoch else { return }
        let anchor = update.anchor
        let pose = update.event != .removed && anchor.isTracked ? anchor.originFromAnchorTransform : nil
        if anchor.id == pending { lastPendingPose = pose; return }
        guard anchor.id == savedID else { return }
        if let pose {
            transform = pose
            status = .anchored
        } else {
            transform = Self.previewTransform
            status = .locating
        }
    }

    private func forget() async {
        let old = savedID
        savedID = nil
        UserDefaults.standard.removeObject(forKey: Self.preferenceKey)
        transform = Self.previewTransform
        status = session == nil ? .preview : .aim
        if let old, let world { try? await world.removeAnchor(forID: old) }
    }

    func stop() {
        generation = UUID()
        tracking?.cancel()
        authorization?.cancel()
        tracking = nil
        authorization = nil
        session?.stop()
        session = nil
        planes = nil
        world = nil
        pending = nil
        lastPendingPose = nil
        transform = Self.previewTransform
        status = .preview
    }
}

// ARKit's plane extent has local x/z axes with y as the plane normal.
// Keep the board upright and facing the person, with a small physical offset.
private func closestWall(_ planes: [PlaneAnchor], head: simd_float4x4) -> simd_float4x4? {
    let eye = xyz(head.columns.3)
    let ray = -xyz(head.columns.2)
    let up = SIMD3<Float>(0, 1, 0)
    var closest: (distance: Float, pose: simd_float4x4)?
    for anchor in planes where anchor.alignment == .vertical {
        guard case .wall = anchor.classification else { continue }
        let extent = anchor.geometry.extent
        let frame = anchor.originFromAnchorTransform * extent.anchorFromExtentTransform
        let center = xyz(frame.columns.3)
        let planeNormal = simd_normalize(xyz(frame.columns.1))
        let denominator = simd_dot(ray, planeNormal)
        guard abs(denominator) > 0.24 else { continue }
        let distance = simd_dot(center - eye, planeNormal) / denominator
        guard (0.65...4).contains(distance), closest.map({ distance < $0.distance }) ?? true else { continue }
        let hit = eye + distance * ray
        let delta = hit - center
        // Require a real margin inside the measured wall, not a tiny detected fragment or edge.
        let extentX = simd_normalize(xyz(frame.columns.0))
        let extentZ = simd_normalize(xyz(frame.columns.2))
        let marginX = 0.41 * abs(simd_dot(extentX, up)) + 0.62 * sqrt(max(0, 1 - pow(simd_dot(extentX, up), 2)))
        let marginZ = 0.41 * abs(simd_dot(extentZ, up)) + 0.62 * sqrt(max(0, 1 - pow(simd_dot(extentZ, up), 2)))
        guard abs(simd_dot(delta, extentX)) + marginX < extent.width / 2,
              abs(simd_dot(delta, extentZ)) + marginZ < extent.height / 2 else { continue }
        var facing = planeNormal - up * simd_dot(planeNormal, up)
        guard simd_length_squared(facing) > 0.7 else { continue }
        facing = simd_normalize(facing)
        if simd_dot(facing, eye - hit) < 0 { facing = -facing }
        let right = simd_normalize(simd_cross(up, facing))
        closest = (distance, simd_float4x4(
            SIMD4<Float>(right, 0), SIMD4<Float>(up, 0), SIMD4<Float>(facing, 0),
            SIMD4<Float>(hit + 0.022 * facing, 1)
        ))
    }
    return closest?.pose
}

private func xyz(_ value: SIMD4<Float>) -> SIMD3<Float> { SIMD3<Float>(value.x, value.y, value.z) }
#endif
