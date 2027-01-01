import CoreLocation
import Foundation

/// Zero-dependency GPX 1.1 parser/generator and flexible coordinate parser.
enum GPXTools {
    static func parseCoordinates(from data: Data) -> [CLLocationCoordinate2D] {
        GPXParser(data: data).parse()
    }

    static func exportGPX(name: String, coordinates: [CLLocationCoordinate2D]) -> String {
        let safeName = escapeXML(name.isEmpty ? "PinDrop Route" : name)
        let timestamp = ISO8601DateFormatter().string(from: Date())
        var xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="PinDrop" xmlns="http://www.topografix.com/GPX/1/1">
          <metadata>
            <name>\(safeName)</name>
            <time>\(timestamp)</time>
          </metadata>
          <trk>
            <name>\(safeName)</name>
            <trkseg>
        """
        for c in coordinates {
            xml += String(format: "\n      <trkpt lat=\"%.6f\" lon=\"%.6f\"></trkpt>", c.latitude, c.longitude)
        }
        xml += """

            </trkseg>
          </trk>
        </gpx>
        """
        return xml
    }

    static func exportTemporaryURL(name: String, coordinates: [CLLocationCoordinate2D]) -> URL? {
        let slug = name
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        let fileName = (slug.isEmpty ? "pindrop-route" : slug) + ".gpx"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        guard let data = exportGPX(name: name, coordinates: coordinates).data(using: .utf8) else { return nil }
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    static func parseCoordinateText(_ raw: String) -> CLLocationCoordinate2D? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let patterns = [
            #"@(-?\d{1,3}\.\d+),\s*(-?\d{1,3}\.\d+)"#,
            #"(?:ll|q|query|center|daddr|saddr)=(-?\d{1,3}\.\d+)(?:%2C|,)\s*(-?\d{1,3}\.\d+)"#,
            #"^\s*(-?\d{1,3}(?:\.\d+)?)\s*[,;\s]\s*(-?\d{1,3}(?:\.\d+)?)\s*$"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
               let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
               match.numberOfRanges == 3,
               let r1 = Range(match.range(at: 1), in: text),
               let r2 = Range(match.range(at: 2), in: text),
               let lat = Double(text[r1]),
               let lon = Double(text[r2]),
               abs(lat) <= 90, abs(lon) <= 180 {
                return CLLocationCoordinate2D(latitude: lat, longitude: lon)
            }
        }
        return nil
    }

    private static func escapeXML(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}

private final class GPXParser: NSObject, XMLParserDelegate {
    private let parser: XMLParser
    private var trkPoints: [CLLocationCoordinate2D] = []
    private var rtePoints: [CLLocationCoordinate2D] = []
    private var wayPoints: [CLLocationCoordinate2D] = []

    init(data: Data) {
        self.parser = XMLParser(data: data)
        super.init()
        self.parser.delegate = self
    }

    func parse() -> [CLLocationCoordinate2D] {
        parser.parse()
        if !trkPoints.isEmpty { return trkPoints }
        if !rtePoints.isEmpty { return rtePoints }
        return wayPoints
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        guard let latStr = attributeDict["lat"],
              let lonStr = attributeDict["lon"],
              let lat = Double(latStr),
              let lon = Double(lonStr),
              abs(lat) <= 90, abs(lon) <= 180 else { return }
        let coord = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        switch elementName.lowercased() {
        case "trkpt": trkPoints.append(coord)
        case "rtept": rtePoints.append(coord)
        case "wpt": wayPoints.append(coord)
        default: break
        }
    }
}
