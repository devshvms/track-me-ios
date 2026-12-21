import CoreGraphics

enum InspectionViewport {
    /// The SDK projects the markers into view points. Checking neighbouring cells preserves
    /// distance across grid boundaries and avoids comparing every marker with every other marker.
    static func spaced<T>(
        _ candidates: [T],
        in viewport: CGSize,
        spacing: CGFloat = 48,
        project: (T) -> CGPoint?
    ) -> [T] {
        guard viewport.width > 0, viewport.height > 0, spacing > 0 else { return [] }
        let bounds = CGRect(origin: .zero, size: viewport)
        var cells: [Cell: [CGPoint]] = [:]
        let minimumSquared = spacing * spacing
        return candidates.filter { candidate in
            guard let point = project(candidate), bounds.contains(point) else { return false }
            let column = Int(point.x / spacing)
            let row = Int(point.y / spacing)
            for x in (column - 1)...(column + 1) {
                for y in (row - 1)...(row + 1) {
                    if cells[Cell(x: x, y: y)]?.contains(where: { other in
                        let dx = point.x - other.x
                        let dy = point.y - other.y
                        return dx * dx + dy * dy < minimumSquared
                    }) == true { return false }
                }
            }
            cells[Cell(x: column, y: row), default: []].append(point)
            return true
        }
    }

    private struct Cell: Hashable {
        let x: Int
        let y: Int
    }
}
