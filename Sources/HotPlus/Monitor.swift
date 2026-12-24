import AppKit
import Combine

/// Lit la température au rythme choisi et suit la pression thermique du système.
final class Monitor: ObservableObject {
    @Published private(set) var reading: Reading?
    @Published private(set) var cpu: Int?
    @Published private(set) var gpu: Int?
    @Published private(set) var ram: (percent: Int, usedGB: Double, totalGB: Double)?
    @Published private(set) var swap: (usedGB: Double, totalGB: Double)?
    @Published private(set) var hog: AppEnergy.Hog?
    /// Charge CPU globale, popover ouvert : même cadence (2 s) et même lissage que le CPU des apps, pour que « restant » colle au Top 5.
    @Published private(set) var liveCPU: Int?
    @Published private(set) var liveWatts: Double?
    @Published private(set) var liveRAM: (percent: Int, usedGB: Double, totalGB: Double)?
    /// Page « Top 5 » affichée dans le popover (nil : page principale). Les valeurs se mettent à jour toutes les 2 s.
    @Published var topPage: AppEnergy.Resource? {
        // Au retour (nil), la liste reste en place : elle doit glisser hors de la bulle avec sa page.
        didSet { if topPage != oldValue, topPage != nil { tops = []; refreshTop() } }
    }
    @Published private(set) var tops: [AppEnergy.Top] = []
    @Published private(set) var topReady = false
    @Published private(set) var pressure = Pressure(ProcessInfo.processInfo.thermalState)

    /// Toutes les mesures se font ici, jamais sur le fil principal (15 à 35 ms chacune) : les objets de mesure n'appartiennent qu'à cette file.
    private let work = DispatchQueue(label: "fr.ligrade.hotplus.mesures", qos: .utility)
    private let sensor = ThermalSensor()
    private let cpuUsage = CPUUsage()
    private let liveUsage = CPUUsage()
    private var liveEMA: Double?
    private let energy = AppEnergy()
    // Fil principal.
    private var hogTimer: Timer?
    private var session = 0 // change à chaque ouverture ou fermeture : une mesure arrivée trop tard est ignorée
    private var latestTops: [AppEnergy.Resource: [AppEnergy.Top]] = [:] // prêtes d'avance : la page s'ouvre déjà remplie

    /// Suivi des apps gourmandes, activé seulement pendant que le popover est ouvert (minuterie dédiée, cadence fixe).
    var watchApps = false {
        didSet {
            guard watchApps != oldValue else { return }
            hogTimer?.invalidate(); hogTimer = nil
            session += 1
            hog = nil
            topPage = nil; tops = []; latestTops = [:]
            AppIcons.clear()
            liveCPU = nil; liveRAM = nil; liveWatts = nil
            work.async { [self] in energy.reset(); liveEMA = nil }
            guard watchApps else { return }
            measureApps(first: true) // première mesure, la suivante donne l'écart
            let t = Timer(timeInterval: AppEnergy.interval, repeats: true) { [weak self] _ in self?.measureApps(first: false) }
            t.tolerance = 0.2
            RunLoop.main.add(t, forMode: .common)
            hogTimer = t
        }
    }

    private func refreshTop() {
        guard let r = topPage else { return }
        let t = latestTops[r]
        topReady = t != nil
        if (t ?? []) != tops { tops = t ?? [] }
    }

    private func measureApps(first: Bool) {
        let id = session
        let running = NSWorkspace.shared.runningApplications // liste tenue à jour par le fil principal
        work.async { [self] in
            let load = liveUsage.read()
            let hog = energy.read(running, total: load.map(Double.init))
            if !first, let c = load {
                liveEMA = liveEMA.map { $0 + AppEnergy.alpha * (Double(c) - $0) } ?? Double(c)
            }
            let cpu = liveEMA.map { Int($0.rounded()) }
            let ram = first ? nil : RAMUsage.read(), watts = SystemPower.read()
            var tops: [AppEnergy.Resource: [AppEnergy.Top]] = [.ram: energy.top(.ram, running)]
            if energy.ready { tops[.cpu] = energy.top(.cpu, running) }
            DispatchQueue.main.async { [self] in
                guard id == session else { return }
                latestTops = tops
                liveWatts = watts
                if !first { liveCPU = cpu; liveRAM = ram; self.hog = hog } // valeurs mises à jour toutes les 2 s
                refreshTop()
            }
        }
    }

    private var timer: Timer?
    private var bag = Set<AnyCancellable>()

    init() {
        NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)
            .receive(on: DispatchQueue.main) // macOS poste cette notification sur une file d'arrière-plan
            .sink { [weak self] _ in self?.pressure = Pressure(ProcessInfo.processInfo.thermalState) }
            .store(in: &bag)
        Settings.shared.$interval.removeDuplicates().sink { [weak self] s in self?.schedule(s) }.store(in: &bag)
    }

    var level: Level? { reading.map { Level.from(celsius: $0.max) } }

    private func schedule(_ seconds: Int) {
        timer?.invalidate()
        refresh()
        let t = Timer(timeInterval: TimeInterval(seconds), repeats: true) { [weak self] _ in self?.refresh() }
        t.tolerance = TimeInterval(seconds) * 0.3 // laisse macOS regrouper les réveils
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func refresh() {
        work.async { [self] in
            let t = sensor.read(), c = cpuUsage.read(), g = GPUUsage.read(), r = RAMUsage.read(), s = SwapUsage.read()
            DispatchQueue.main.async { [self] in
                reading = t; cpu = c ?? cpu; gpu = g; ram = r; swap = s
            }
        }
    }
}
