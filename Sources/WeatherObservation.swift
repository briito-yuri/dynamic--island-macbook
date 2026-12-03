import CoreLocation
import Foundation

struct WeatherObservation: Decodable {
    let icaoId: String
    let obsTime: TimeInterval
    let temp: Double?
    let wxString: String?
    let clouds: [Cloud]?
    let lat: Double
    let lon: Double

    struct Cloud: Decodable { let cover: String }

    var date: Date { Date(timeIntervalSince1970: obsTime) }
    var sky: Sky {
        let tokens = (wxString ?? "").split(separator: " ")
        if tokens.contains(where: { $0.contains("SN") || $0.contains("SG") }) { return .snow }
        if tokens.contains(where: { !$0.hasPrefix("VC") && ($0.contains("RA") || $0.contains("DZ") || $0.contains("TS")) }) { return .rain }
        if tokens.contains(where: { $0.contains("FG") || $0.contains("BR") }) { return .cloudy }
        if (clouds ?? []).contains(where: { ["SCT", "BKN", "OVC", "VV"].contains($0.cover) }) { return .cloudy }
        return .clear
    }

    var description: String {
        if let wxString, wxString.contains("FG") { return "Nevoeiro" }
        if sky == .clear && (clouds ?? []).contains(where: { $0.cover == "FEW" }) { return "Poucas nuvens" }
        if sky == .cloudy, (clouds ?? []).contains(where: { $0.cover == "SCT" }),
           !(clouds ?? []).contains(where: { ["BKN", "OVC", "VV"].contains($0.cover) }) { return "Parcialmente nublado" }
        return sky.rawValue
    }

    func distance(from place: WeatherPlace) -> Double {
        CLLocation(latitude: place.latitude, longitude: place.longitude)
            .distance(from: CLLocation(latitude: lat, longitude: lon)) / 1000
    }

    static func fetch(place: WeatherPlace) async -> Self? {
        let latMargin = 0.38
        let lonMargin = min(3, latMargin / max(0.1, cos(place.latitude * .pi / 180)))
        let bounds = [max(-90, place.latitude - latMargin), max(-180, place.longitude - lonMargin),
                      min(90, place.latitude + latMargin), min(180, place.longitude + lonMargin)]
        var endpoint = URLComponents(string: "https://aviationweather.gov/api/data/metar")!
        endpoint.queryItems = [
            URLQueryItem(name: "bbox", value: bounds.map { String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), $0) }.joined(separator: ",")),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "hours", value: "2")
        ]
        guard let url = endpoint.url,
              let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 6)),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let reports = try? JSONDecoder().decode([Self].self, from: data) else { return nil }
        return reports.filter {
            $0.temp != nil && (-300...4500).contains(Date().timeIntervalSince($0.date)) && $0.distance(from: place) <= 40
        }.min {
            if $0.icaoId == $1.icaoId { return $0.obsTime > $1.obsTime }
            return $0.distance(from: place) < $1.distance(from: place)
        }
    }
}
