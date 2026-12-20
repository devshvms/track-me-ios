import Foundation

/// TASK-425 (G4) — scopes live map geometry copies, redraw cadence, and thermal throttling
/// strictly to map visibility. Zero effect on local GPS capture, persistence, or Live Share.
nonisolated enum ThermalLevel: Equatable, Sendable {
    case nominal
    case moderate
    case severe
    case critical

    static func fromProcessInfo(_ state: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState) -> ThermalLevel {
        switch state {
        case .critical: return .critical
        case .serious: return .severe
        case .fair: return .moderate
        case .nominal: return .nominal
        @unknown default: return .nominal
        }
    }
}

nonisolated struct MapRenderBudget: Equatable, Sendable {
    let shouldBuildGeometry: Bool
    let minRebuildIntervalSeconds: TimeInterval
    let maxPolylinePoints: Int
    let allowHeavyAnimations: Bool
    let deferRecoverableExports: Bool
}

nonisolated enum MapPresentationPolicy {
    static func budget(isMapVisible: Bool, thermalLevel: ThermalLevel) -> MapRenderBudget {
        guard isMapVisible else {
            return MapRenderBudget(
                shouldBuildGeometry: false,
                minRebuildIntervalSeconds: .infinity,
                maxPolylinePoints: 0,
                allowHeavyAnimations: false,
                deferRecoverableExports: thermalLevel == .severe || thermalLevel == .critical
            )
        }
        switch thermalLevel {
        case .nominal:
            return MapRenderBudget(
                shouldBuildGeometry: true,
                minRebuildIntervalSeconds: 0.0,
                maxPolylinePoints: 2_000,
                allowHeavyAnimations: true,
                deferRecoverableExports: false
            )
        case .moderate:
            return MapRenderBudget(
                shouldBuildGeometry: true,
                minRebuildIntervalSeconds: 1.0,
                maxPolylinePoints: 1_000,
                allowHeavyAnimations: true,
                deferRecoverableExports: false
            )
        case .severe:
            return MapRenderBudget(
                shouldBuildGeometry: true,
                minRebuildIntervalSeconds: 2.5,
                maxPolylinePoints: 400,
                allowHeavyAnimations: false,
                deferRecoverableExports: true
            )
        case .critical:
            return MapRenderBudget(
                shouldBuildGeometry: true,
                minRebuildIntervalSeconds: 5.0,
                maxPolylinePoints: 200,
                allowHeavyAnimations: false,
                deferRecoverableExports: true
            )
        }
    }

    static func decimateForDisplay<T>(_ points: [T], maxPoints: Int) -> [T] {
        guard maxPoints > 0, !points.isEmpty else { return [] }
        guard points.count > maxPoints else { return points }
        if maxPoints == 1, let last = points.last { return [last] }
        if maxPoints == 2, let first = points.first, let last = points.last { return [first, last] }
        let step = max(1, Int(ceil(Double(points.count - 1) / Double(maxPoints - 1))))
        var out: [T] = []
        out.reserveCapacity(maxPoints)
        var i = 0
        while i < points.count - 1 {
            out.append(points[i])
            i += step
        }
        if let last = points.last {
            out.append(last)
        }
        return out
    }
}

/// Pure visibility-gated geometry rebuild tracker guaranteeing zero hidden coordinate copies
/// and fast foreground return without replaying a backlog.
nonisolated final class VisibleMapGeometryGate<T> {
    private var lastBuildTime: TimeInterval = -.infinity
    private(set) var rebuildCount: Int = 0
    private(set) var hiddenSkipCount: Int = 0
    private(set) var cachedPoints: [T] = []

    func update(
        source: [T],
        isMapVisible: Bool,
        thermalLevel: ThermalLevel,
        nowSeconds: TimeInterval,
        forceReturnFrame: Bool = false
    ) -> [T] {
        let budget = MapPresentationPolicy.budget(isMapVisible: isMapVisible, thermalLevel: thermalLevel)
        guard budget.shouldBuildGeometry else {
            hiddenSkipCount += 1
            return []
        }
        let elapsed = lastBuildTime.isFinite ? (nowSeconds - lastBuildTime) : .infinity
        if !forceReturnFrame && elapsed < budget.minRebuildIntervalSeconds && !cachedPoints.isEmpty {
            return cachedPoints
        }
        cachedPoints = MapPresentationPolicy.decimateForDisplay(source, maxPoints: budget.maxPolylinePoints)
        lastBuildTime = nowSeconds
        rebuildCount += 1
        return cachedPoints
    }
}
