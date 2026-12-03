import AppKit
import SwiftUI

enum Sky: String, CaseIterable {
    case clear = "Céu limpo"
    case cloudy = "Nublado"
    case rain = "Chuva"
    case snow = "Neve"

    init(code: Int) {
        switch code {
        case 0, 1: self = .clear
        case 2, 3, 45, 48: self = .cloudy
        case 71...77, 85, 86: self = .snow
        default: self = .rain
        }
    }
}

struct Forecast: Decodable {
    struct Current: Decodable {
        let temperature_2m: Double
        let weather_code: Int
        let is_day: Int?
    }
    struct Daily: Decodable {
        let temperature_2m_max: [Double]
        let temperature_2m_min: [Double]
    }
    let current: Current
    let daily: Daily

    static func fetch(place: WeatherPlace = .maceio) async throws -> Forecast {
        var endpoint = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        endpoint.queryItems = [
            URLQueryItem(name: "latitude", value: String(place.latitude)),
            URLQueryItem(name: "longitude", value: String(place.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code,is_day"),
            URLQueryItem(name: "daily", value: "temperature_2m_max,temperature_2m_min"),
            URLQueryItem(name: "forecast_days", value: "1"),
            URLQueryItem(name: "temperature_unit", value: "celsius"),
            URLQueryItem(name: "timezone", value: "auto")
        ]
        guard let url = endpoint.url else { throw URLError(.badURL) }
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 12))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(Self.self, from: data)
    }
}

struct WeatherPanel: View {
    @Environment(\.islandPalette) private var palette
    @ObservedObject var locations: WeatherPlaces
    let takeKeyboardFocus: () -> Void
    let releaseKeyboardFocus: () -> Void
    @FocusState private var searchFocused: Bool
    @State private var forecast: Forecast?
    @State private var observation: WeatherObservation?
    @AppStorage("ilha.weather.systemOnly") private var systemOnly = false
    @State private var loadedPlace: WeatherPlace?
    @State private var unavailable = false
    @State private var managing = false
    @State private var showingCredits = false
    @State private var query = ""
    @State private var results: [WeatherPlace] = []
    @State private var searchMessage: String?
    @State private var searching = false

    private var currentForecast: Forecast? { loadedPlace == locations.selected ? forecast : nil }
    private var currentObservation: WeatherObservation? { loadedPlace == locations.selected ? observation : nil }
    private var sky: Sky { currentObservation?.sky ?? currentForecast.map { Sky(code: $0.current.weather_code) } ?? .cloudy }
    private var temperature: Double? { currentObservation?.temp ?? currentForecast?.current.temperature_2m }

    var body: some View {
        Group {
            if managing { locationsView }
            else { forecastView }
        }
        .onChange(of: managing) { _, open in if !open { releaseKeyboardFocus() } }
        .onDisappear { releaseKeyboardFocus() }
        .task(id: RefreshKey(place: locations.selected, systemOnly: systemOnly)) {
            guard !systemOnly else { return }
            let place = locations.selected
            unavailable = false
            while !Task.isCancelled {
                async let measured = WeatherObservation.fetch(place: place)
                async let modeled = try? Forecast.fetch(place: place)
                let (reading, prediction) = await (measured, modeled)
                guard !Task.isCancelled else { return }
                forecast = prediction
                observation = reading
                loadedPlace = place
                unavailable = reading == nil && prediction == nil
                try? await Task.sleep(for: .seconds(600))
            }
        }
    }

    private struct RefreshKey: Equatable { let place: WeatherPlace; let systemOnly: Bool }

    private var forecastView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                palette.title("Previsão do tempo")
                Spacer()
                Button {
                    managing = true
                    takeKeyboardFocus()
                } label: {
                    Label("Locais", systemImage: "location").font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 10).frame(height: 28)
                        .islandControl(palette)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if systemOnly {
                VStack(alignment: .leading, spacing: 9) {
                    Label("Tempo do Mac", systemImage: "cloud.sun").font(.system(size: 19, weight: .semibold))
                    Text("Abra o Tempo para consultar as cidades configuradas no macOS.")
                        .font(.callout).foregroundStyle(palette.muted)
                    Button("Abrir Tempo", action: openSystemWeather)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).padding(.horizontal, 16)
                    .islandControl(palette, radius: 16, subtle: true)
            } else {
                conditionsCard
            }
            HStack(spacing: 12) {
                Button("Abrir no Tempo", action: openSystemWeather).buttonStyle(.plain)
                Spacer()
                if !systemOnly {
                    Button { showingCredits.toggle() } label: {
                        Image(systemName: "info.circle").font(.system(size: 13))
                            .frame(width: 20, height: 20).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("Sobre os dados do clima").help("Sobre os dados")
                }
            }.font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.accent)
        }.padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 14)
            .overlay(alignment: .bottomTrailing) {
                if showingCredits && !systemOnly {
                    weatherCredits.padding(.trailing, 22).padding(.bottom, 40)
                }
            }
    }

    private var weatherCredits: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Sobre os dados").font(.system(size: 13, weight: .semibold))
                Spacer()
                Button { showingCredits = false } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
                        .frame(width: 20, height: 20).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Fechar informações")
            }
            Text("A condição observada pode variar em relação ao seu endereço.")
                .font(.system(size: 11)).foregroundStyle(palette.muted)
            Link("Observações · Aviation Weather Center", destination: URL(string: "https://aviationweather.gov/data/api/")!)
            Link("Previsão · Open-Meteo", destination: URL(string: "https://open-meteo.com/")!)
            HStack(spacing: 4) {
                Link("CC BY 4.0", destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!)
                Text("· valores arredondados").foregroundStyle(palette.muted)
            }
        }.font(.system(size: 11)).padding(12).frame(width: 238)
            .background(palette.shell, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(palette.muted.opacity(0.32)))
            .shadow(radius: 12, y: 4)
    }

    private var conditionsCard: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 16).fill(LinearGradient(colors: sky.gradient, startPoint: .topLeading, endPoint: .bottomTrailing))
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(locations.selected.name).font(.system(size: 15, weight: .semibold))
                            .lineLimit(1).minimumScaleFactor(0.8)
                        Text(temperature.map { "\(Int($0.rounded())) °C" } ?? "— °C")
                            .font(.system(size: 52, weight: .light, design: .rounded)).monospacedDigit()
                            .contentTransition(.numericText())
                            .accessibilityLabel(temperature.map { "\(Int($0.rounded())) graus Celsius" } ?? "Temperatura indisponível")
                        Text(currentObservation?.description ?? (currentForecast != nil ? sky.rawValue : unavailable ? "Dados indisponíveis" : "Buscando condições"))
                            .font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        if let daily = currentForecast?.daily, let low = daily.temperature_2m_min.first,
                           let high = daily.temperature_2m_max.first {
                            Text("Hoje   ↓ \(Int(low.rounded()))°   ↑ \(Int(high.rounded()))°")
                                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.85))
                                .accessibilityLabel("Previsão de hoje: mínima \(Int(low.rounded())) e máxima \(Int(high.rounded())) graus")
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    WeatherIllustration(sky: sky, isDay: currentForecast?.current.is_day != 0).frame(width: proxy.size.width * 0.43, height: max(70, proxy.size.height - 29))
                }.padding(.horizontal, 24).padding(.bottom, 24)
                    .frame(maxHeight: .infinity)
                if locations.places.count > 1 {
                    HStack(spacing: 5) {
                        arrow("chevron.left", "Local anterior", -1)
                        arrow("chevron.right", "Próximo local", 1)
                    }.padding(9)
                }
                HStack {
                    if let reading = currentObservation {
                        Text("Observado às \(reading.date.formatted(date: .omitted, time: .shortened))")
                    } else if currentForecast != nil {
                        Text("Condição estimada")
                    }
                    Spacer()
                }.font(.system(size: 10)).foregroundStyle(.white.opacity(0.76))
                    .padding(.horizontal, 13).padding(.bottom, 9)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }.foregroundStyle(.white).clipShape(.rect(cornerRadius: 16))
    }

    private func openSystemWeather() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.weather") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    private var locationsView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                palette.title("Locais")
                Spacer()
                Button("Voltar à previsão") { managing = false }.buttonStyle(.plain).foregroundStyle(palette.accent)
            }
            HStack {
                TextField("Adicionar cidade", text: $query).textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onAppear { searchFocused = true }
                    .padding(.horizontal, 10).frame(height: 32)
                    .background(palette.row, in: .rect(cornerRadius: 8))
                    .onSubmit(search)
                Button("Buscar", action: search).disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || searching)
                Button { locations.askForLocation() } label: {
                    Label("Usar localização do Mac", systemImage: "location")
                }.disabled(locations.locating)
            }
            if searching || locations.locating { ProgressView().controlSize(.small) }
            if let message = locations.locationError ?? searchMessage {
                Text(message).font(.caption).foregroundStyle(palette.muted)
            }
            ScrollView {
                VStack(spacing: 5) {
                    ForEach(results) { candidate in
                        Button {
                            locations.save(candidate)
                            results = []
                            query = ""
                            managing = false
                        } label: {
                            HStack {
                                Text(candidate.name)
                                Spacer()
                                Image(systemName: "plus")
                            }.padding(.horizontal, 10).frame(height: 30)
                                .background(palette.tab, in: .rect(cornerRadius: 6))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    ForEach(locations.places) { place in
                        HStack {
                            Button {
                                locations.select(place)
                                managing = false
                            } label: {
                                HStack {
                                    Text(place.name)
                                    Spacer()
                                    if locations.selected == place { Image(systemName: "checkmark").foregroundStyle(palette.accent) }
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            if locations.places.count > 1 {
                                Button { locations.remove(place) } label: {
                                    Image(systemName: "minus.circle").foregroundStyle(palette.muted)
                                }.buttonStyle(.plain).accessibilityLabel("Remover \(place.name)")
                            }
                        }.padding(.horizontal, 10).frame(height: 34)
                            .background(palette.row, in: .rect(cornerRadius: 8))
                    }
                }
            }
            Toggle("Consultar só no app Tempo do Mac", isOn: $systemOnly)
                .toggleStyle(.switch).controlSize(.small).font(.system(size: 12))
            if !systemOnly {
                Text("Usamos apenas as coordenadas aproximadas do local escolhido para consultar o clima.")
                    .font(.system(size: 11)).foregroundStyle(palette.muted)
            }
        }.padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 12)
    }

    private func search() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !searching else { return }
        searching = true
        searchMessage = nil
        results = []
        Task {
            defer { searching = false }
            do {
                results = try await WeatherPlace.search(text)
                if results.isEmpty { searchMessage = "Nenhuma cidade encontrada." }
            } catch {
                searchMessage = "A busca de cidades está indisponível. Tente novamente."
            }
        }
    }

    private func arrow(_ symbol: String, _ label: String, _ delta: Int) -> some View {
        Button {
            locations.advance(delta)
        } label: {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).frame(width: 28, height: 28)
                .background(.black.opacity(0.35), in: Circle())
        }.buttonStyle(.plain).accessibilityLabel(label)
    }

    private func temperatureColor(_ value: Double) -> Color {
        let cold = min(1, max(0, (22 - value) / 20))
        let warm = min(1, max(0, (value - 23) / 6))
        return Color(red: 0.97 - cold * 0.48, green: 0.97 - cold * 0.17 - warm * 0.42,
                     blue: 1 - warm * 0.48)
    }
}
