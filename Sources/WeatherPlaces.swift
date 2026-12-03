import CoreLocation
import MapKit
import SwiftUI

struct WeatherPlace: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    let latitude: Double
    let longitude: Double

    static let maceio = Self(id: "maceio", name: "Maceió, AL", latitude: -9.6658, longitude: -35.7353)

    init(id: String = UUID().uuidString, name: String, latitude: Double, longitude: Double) {
        self.id = id
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
    }

    static func search(_ text: String) async throws -> [Self] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        request.resultTypes = [.address]
        let items = try await MKLocalSearch(request: request).start().mapItems
        return Array(items.prefix(5).map { item in
            let placemark = item.placemark
            let title = [placemark.locality ?? item.name, placemark.administrativeArea, placemark.country]
                .compactMap { $0 }.joined(separator: ", ")
            return Self(name: title.isEmpty ? text : title, latitude: placemark.coordinate.latitude,
                        longitude: placemark.coordinate.longitude)
        }.reduce(into: [Self]()) { places, next in
            if !places.contains(where: { $0.name == next.name }) { places.append(next) }
        })
    }
}

@MainActor
final class WeatherPlaces: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var places: [WeatherPlace]
    @Published private(set) var selected: WeatherPlace
    @Published private(set) var locating = false
    @Published private(set) var locationError: String?
    private let manager = CLLocationManager()
    private var permissionRequest: CheckedContinuation<Bool, Never>?
    private static let placesKey = "ilha.weather.locations"
    private static let selectionKey = "ilha.weather.location"

    override init() {
        let saved = UserDefaults.standard.data(forKey: Self.placesKey).flatMap { try? JSONDecoder().decode([WeatherPlace].self, from: $0) }
        let available = saved.flatMap { $0.isEmpty ? nil : $0 } ?? [.maceio]
        places = available
        selected = available.first { $0.id == UserDefaults.standard.string(forKey: Self.selectionKey) } ?? available[0]
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
    }

    func select(_ place: WeatherPlace) {
        selected = place
        UserDefaults.standard.set(place.id, forKey: Self.selectionKey)
    }

    func save(_ place: WeatherPlace) {
        if let index = places.firstIndex(where: { $0.id == place.id || $0.name == place.name }) {
            let original = places[index]
            let updated = WeatherPlace(id: original.id, name: place.name, latitude: place.latitude, longitude: place.longitude)
            places[index] = updated
            select(updated)
        } else {
            places.append(place)
            select(place)
        }
        persist()
    }

    func remove(_ place: WeatherPlace) {
        guard places.count > 1 else { return }
        places.removeAll { $0.id == place.id }
        if selected.id == place.id { select(places[0]) }
        persist()
    }

    func advance(_ delta: Int) {
        guard let index = places.firstIndex(where: { $0.id == selected.id }) else { return }
        select(places[(index + delta + places.count) % places.count])
    }

    func requestLocationPermission() async -> Bool {
        if manager.authorizationStatus == .notDetermined {
            return await withCheckedContinuation { continuation in
                permissionRequest = continuation
                manager.requestWhenInUseAuthorization()
            }
        }
        return locationAuthorized
    }

    private var locationAuthorized: Bool {
        manager.authorizationStatus == .authorizedAlways
    }

    func askForLocation() {
        guard !locating else { return }
        locationError = nil
        locating = true
        requestLocationIfAllowed()
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            guard self.manager.authorizationStatus != .notDetermined else { return }
            if let permissionRequest {
                self.permissionRequest = nil
                permissionRequest.resume(returning: locationAuthorized)
            }
            if locating { requestLocationIfAllowed() }
        }
    }

    private func requestLocationIfAllowed() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways:
            manager.requestLocation()
        default:
            locating = false
            locationError = "Permita a localização em Ajustes do Sistema › Privacidade e Segurança."
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        // Forecasts use approximate city-level coordinates rather than a precise fix.
        let latitude = (location.coordinate.latitude * 100).rounded() / 100
        let longitude = (location.coordinate.longitude * 100).rounded() / 100
        Task { @MainActor in
            guard locating else { return }
            let approximate = CLLocation(latitude: latitude, longitude: longitude)
            let place = try? await CLGeocoder().reverseGeocodeLocation(approximate).first
            let name = [place?.locality, place?.administrativeArea].compactMap { $0 }.joined(separator: ", ")
            save(WeatherPlace(id: "mac", name: name.isEmpty ? "Localização do Mac" : name,
                              latitude: latitude, longitude: longitude))
            locating = false
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            locating = false
            locationError = "Localização indisponível. Você pode buscar uma cidade pelo nome."
        }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(places) else { return }
        UserDefaults.standard.set(data, forKey: Self.placesKey)
    }
}
