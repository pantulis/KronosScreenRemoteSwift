import Foundation

/// Load/save the touch-calibration mesh + bias dots — port of storage.py `load_cal`/`save_cal`.
/// JSON: `{grid_size, mesh:[[col,row,ox,oy]] (sparse: nonzero offsets only), bias_dots:[[nx,ny]]}`.
/// Falls back to the bundled `Resources/cal_data.json` when no user copy exists.
enum CalStore {
    private static var fileURL: URL {
        SettingsStore.shared.configDirectory.appendingPathComponent("cal_data.json")
    }

    static func load() -> (CalMesh, [CalBiasDot]) {
        let data = (try? Data(contentsOf: fileURL)) ?? Res.data("cal_data", ext: "json")
        guard let data,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return (CalMesh(), []) }

        var size = (root["grid_size"] as? Int) ?? 5
        if ![3, 4, 5].contains(size) { size = 5 }
        let mesh = CalMesh(cols: size, rows: size)
        for entry in (root["mesh"] as? [[Int]]) ?? [] where entry.count >= 4 {
            mesh.setOffset(entry[0], entry[1], entry[2], entry[3])
        }
        var dots: [CalBiasDot] = []
        for d in (root["bias_dots"] as? [[Int]]) ?? [] where d.count >= 2 {
            dots.append(CalBiasDot(nx: d[0], ny: d[1]))
        }
        return (mesh, dots)
    }

    static func save(_ mesh: CalMesh, _ dots: [CalBiasDot]) {
        var meshArr: [[Int]] = []
        for c in 0..<mesh.cols {
            for r in 0..<mesh.rows {
                let (ox, oy) = mesh.getOffset(c, r)
                if ox != 0 || oy != 0 { meshArr.append([c, r, ox, oy]) }   // sparse
            }
        }
        let root: [String: Any] = [
            "grid_size": mesh.cols,
            "mesh": meshArr,
            "bias_dots": dots.map { [$0.nx, $0.ny] },
        ]
        if let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted]) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
