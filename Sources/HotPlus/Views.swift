import SwiftUI

extension Level {
    /// Même couleur que l'icône du thermomètre.
    var color: Color { Color(nsColor: HotIcon.tones[step]) }
}

struct FlameLogo: View {
    /// Lu dans l'app elle-même : l'icône fournie par macOS (en cache) peut manquer juste après un remplacement de l'app.
    private static let image: NSImage? = Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap { NSImage(contentsOf: $0) } ?? NSApp.applicationIconImage

    var body: some View {
        if let img = Self.image { Image(nsImage: img).resizable().interpolation(.high) }
    }
}

/// Barre de température : dégradé vert → rouge, curseur à la position courante (20–110 °C).
struct TempGauge: View {
    let celsius: Double?
    var body: some View {
        GeometryReader { geo in
            let f = celsius.map { min(max(($0 - 20) / 90, 0), 1) }
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(LinearGradient(colors: [.green, .yellow, .orange, .red], startPoint: .leading, endPoint: .trailing))
                    .opacity(f == nil ? 0.25 : 1)
                    .frame(height: 8)
                if let f {
                    Circle().fill(.white).frame(width: 16, height: 16)
                        .overlay(Circle().strokeBorder(Color.black.opacity(0.18), lineWidth: 1))
                        .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                        .offset(x: f * (geo.size.width - 16))
                }
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 16)
        .animation(.easeOut(duration: 0.4), value: celsius)
    }
}

struct UsageRow: View {
    let label: String
    let percent: Int?
    var detail: String? = nil
    var onTap: (() -> Void)? = nil
    @State private var hover = false

    private var row: some View {
        HStack(spacing: 10) {
            Text(label).font(.caption.weight(.semibold)).frame(width: 34, alignment: .leading)
            ProgressView(value: Double(percent ?? 0), total: 100).tint(percent.map { $0 >= 90 ? .red : $0 >= 70 ? .orange : .accentColor } ?? .gray)
            Text(percent.map { "\($0)%" } ?? "—").font(.caption).monospacedDigit().frame(width: 36, alignment: .trailing)
            Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary)
                .opacity(onTap == nil ? 0 : hover ? 1 : 0.5)
        }
        .padding(.horizontal, 6).padding(.vertical, 3)
    }

    var body: some View {
        Group {
            if let onTap {
                Button(action: onTap) {
                    row
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(hover ? 0.07 : 0)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hover = $0 }
            } else {
                row
            }
        }
        .padding(.horizontal, -6)
        .help(detail ?? "")
    }
}

/// Page « Top 6 » qui glisse à la place de la page principale : les apps qui utilisent le plus le CPU ou la RAM, en direct.
struct TopPage: View {
    @ObservedObject var monitor: Monitor
    let resource: AppEnergy.Resource
    let back: () -> Void
    @ObservedObject var s = Settings.shared
    @State private var pulse = false

    private func gb(_ v: Double) -> String { "\(v.text(s.lang, digits: 1)) \(s.t(.gigabytes))" }

    private var headline: (value: String, caption: String)? {
        switch resource {
        case .cpu:
            guard let w = monitor.liveWatts else { return nil }
            return ("\(w.text(s.lang, digits: 0)) W", s.t(.macPower))
        case .ram:
            guard let r = monitor.liveRAM ?? monitor.ram else { return nil }
            return ("\(r.usedGB.text(s.lang, digits: 1)) / \(r.totalGB.text(s.lang, digits: 0)) \(s.t(.gigabytes))", s.t(.usedLabel))
        }
    }

    private func value(_ t: AppEnergy.Top) -> String {
        switch resource {
        case .cpu: return t.value < 0.5 ? "<1 %" : "\(Int(t.value.rounded())) %"
        case .ram: return gb(t.value)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button(action: back) {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                    Text(s.t(.usage))
                }
                .font(.callout).foregroundStyle(Color.accentColor).contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.t(resource == .cpu ? .cpu : .ram)).font(.system(size: 28, weight: .semibold, design: .rounded))
                    Text(s.t(.topSubtitle)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 2) {
                    // Page CPU : pas de « En direct » ici, macOS ne met les watts à jour qu'environ une fois par minute.
                    if resource == .ram {
                        HStack(spacing: 5) {
                            Circle().fill(Color.green).frame(width: 6, height: 6).opacity(pulse ? 1 : 0.35)
                            Text(s.t(.live)).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        }
                    }
                    // CPU : consommation du Mac en watts. RAM : utilisé / total.
                    if let big = headline {
                        Text(big.value).font(.system(size: 17, weight: .semibold, design: .rounded)).monospacedDigit()
                        Text(big.caption).font(.caption2).foregroundStyle(.secondary)
                        if resource == .cpu { Text(s.t(.macPowerRate)).font(.caption2).foregroundStyle(.tertiary) }
                    }
                    // Swap du Mac (page RAM) : en orange quand plus de la moitié de la RAM part sur le disque.
                    if resource == .ram, s.showSwap, let sw = monitor.swap, sw.usedGB >= 0.05 {
                        Text(s.t(.swap("\(gb(sw.usedGB))")))
                            .font(.caption2.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(sw.usedGB >= (monitor.ram?.totalGB ?? 16) / 2 ? Color.orange : .secondary)
                            .padding(.top, 2)
                    }
                }
            }
            .frame(height: 84, alignment: .top)

            // Zone de liste de hauteur fixe (5 lignes) : la bulle ne change pas de taille quand les valeurs se rafraîchissent.
            Group {
            if monitor.tops.isEmpty {
                HStack(spacing: 8) {
                    if !monitor.topReady { ProgressView().controlSize(.small) }
                    Text(s.t(monitor.topReady ? .nothingToShow : .measuring)).font(.callout).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
            } else {
                let lead = max(monitor.tops.first?.value ?? 1, 0.001)
                VStack(spacing: 4) {
                    ForEach(monitor.tops) { t in
                        TopRow(top: t, name: t.isSystem ? s.t(.system) : t.name, value: value(t), fraction: t.value / lead)
                            .help(t.isSystem ? s.t(.systemHint) : "")
                    }
                }
            }
            }
            .frame(height: 232, alignment: .top)

            Spacer(minLength: 0)
            Text(s.t(resource == .cpu ? .cpuCaption : .ramCaption)).font(.caption2).foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .animation(.easeOut(duration: 0.35), value: monitor.tops)
        .onAppear { withAnimation(.easeInOut(duration: 1).repeatForever(autoreverses: true)) { pulse = true } }
    }
}

/// Une app du Top 6 : icône, nom, barre relative au premier, valeur (pas d'action au clic pour l'instant).
struct TopRow: View {
    let top: AppEnergy.Top
    let name: String
    let value: String
    let fraction: Double

    var body: some View {
            HStack(spacing: 10) {
                if top.isSystem {
                    Image(systemName: "gearshape.fill").font(.system(size: 17)).foregroundStyle(.secondary).frame(width: 24, height: 24)
                } else if let icon = AppIcons.app(top.pid, name: top.name) {
                    Image(nsImage: icon).resizable().frame(width: 24, height: 24)
                } else {
                    RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.2)).frame(width: 24, height: 24)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(name).font(.callout).lineLimit(1)
                        Spacer(minLength: 6)
                        Text(value).font(.callout.weight(.medium)).monospacedDigit()
                    }
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.08))
                            Capsule().fill(Color.accentColor).frame(width: max(3, g.size.width * min(1, fraction)))
                        }
                    }
                    .frame(height: 4)
                }
            }
            .padding(.vertical, 5)
    }
}

/// Petit signalement discret : l'app la plus gourmande du moment.
struct HogNote: View {
    let hog: AppEnergy.Hog
    let text: String
    let lang: String
    @State private var pulse = false

    /// Une mesure ; en orange quand c'est elle qui pèse.
    private func metric(_ label: String, _ value: String, hot: Bool) -> some View {
        HStack(spacing: 3) {
            Text(label).foregroundStyle(.secondary)
            Text(value).monospacedDigit().fontWeight(hot ? .semibold : .regular).foregroundStyle(hot ? Color.orange : .primary)
        }
        .font(.caption2)
    }

    var body: some View {
        HStack(spacing: 8) {
            if let icon = AppIcons.app(hog.pid, name: hog.name) {
                Image(nsImage: icon).resizable().frame(width: 18, height: 18)
            } else {
                Image(systemName: "bolt.fill").foregroundStyle(.orange).frame(width: 18, height: 18)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(text).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Circle().fill(Color.green).frame(width: 5, height: 5).opacity(pulse ? 1 : 0.3)
                        .help(L.live.text(lang))
                    metric("CPU", hog.cpu < 1 ? "<1 %" : "\(hog.cpu) %", hot: Double(hog.cpu) * AppEnergy.cores >= 50) // ≥ la moitié d'un cœur
                    if let g = hog.gpu { metric("GPU", "\(g) %", hot: g >= 30) }
                    if let r = hog.ramGB {
                        metric(L.ram.text(lang), "\(r.text(lang, digits: 1)) \(L.gigabytes.text(lang))", hot: r >= 4)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.orange.opacity(0.12)))
        .help("≈ \(hog.watts.text(lang, digits: 1)) W")
        .onAppear { withAnimation(.easeInOut(duration: 1).repeatForever(autoreverses: true)) { pulse = true } }
    }
}

struct PopoverView: View {
    static let width: CGFloat = 300
    @ObservedObject var monitor: Monitor
    /// Hauteur voulue par la page affichée : l'AppDelegate y ajuste la bulle.
    let onHeight: (CGFloat) -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var mainHeight: CGFloat = 0
    @State private var topHeight: CGFloat = 0
    @ObservedObject var s = Settings.shared

    private func open(_ r: AppEnergy.Resource?) {
        withAnimation(.spring(response: 0.38, dampingFraction: 0.88)) { monitor.topPage = r }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            mainPage
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { mainHeight = $0 }
                .offset(x: monitor.topPage == nil ? 0 : -Self.width)
                .opacity(monitor.topPage == nil ? 1 : 0)
            if let r = monitor.topPage {
                TopPage(monitor: monitor, resource: r) { open(nil) }
                    .padding(20)
                    .frame(width: Self.width)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { topHeight = $0 }
                    .transition(.move(edge: .trailing))
            }
        }
        .frame(width: Self.width)
        // minHeight 0 : la vue suit la bulle, sans déborder, et le contenu reste calé en haut pendant qu'elle change de taille.
        .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
        .clipped()
        .onChange(of: monitor.topPage == nil ? mainHeight : topHeight) { onHeight($0) }
    }

    private func levelIcon(_ l: Level?, size: CGFloat) -> NSImage {
        guard let l else { return pressureIcon(size: size) }
        return AppIcons.drawn("t\(l.step)|\(size)|\(scheme)") { l.icon(size: size) }
    }

    private func pressureIcon(size: CGFloat) -> NSImage {
        AppIcons.drawn("p\(monitor.pressure.step)|\(size)|\(scheme)") { monitor.pressure.icon(size: size) }
    }

    /// Page principale à sa hauteur naturelle (sert aussi à mesurer la bulle avant l'ouverture).
    var mainPage: some View { main.fixedSize(horizontal: false, vertical: true) }

    private var main: some View {
        let level = monitor.level
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 12) {
                Image(nsImage: levelIcon(level, size: 56)).resizable().frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(monitor.reading.map { s.format($0.max) } ?? "—")
                        .font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text(level.map { s.t($0.label) } ?? s.t(.noSensor))
                        .font(.subheadline.weight(.semibold)).foregroundStyle(level?.color ?? .secondary)
                }
                Spacer(minLength: 0)
            }

            if monitor.reading != nil {
                VStack(alignment: .leading, spacing: 8) {
                    TempGauge(celsius: monitor.reading?.max)
                    if let level { Text(s.t(level.tip)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
            } else {
                Text(s.t(.noSensorHint)).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text(s.t(.usage)).font(.caption).foregroundStyle(.secondary)
                UsageRow(label: s.t(.cpu), percent: monitor.liveCPU ?? monitor.cpu) { open(.cpu) } // en direct toutes les 2 s, comme la note
                UsageRow(label: s.t(.ram), percent: (monitor.liveRAM ?? monitor.ram)?.percent,
                         detail: (monitor.liveRAM ?? monitor.ram).map { "\($0.usedGB.text(s.lang, digits: 1)) / \($0.totalGB.text(s.lang, digits: 0)) \(s.t(.gigabytes))" }) { open(.ram) }
                UsageRow(label: s.t(.gpu), percent: monitor.gpu)
                if let hog = monitor.hog {
                    HogNote(hog: hog, text: s.t(hog.tool.map { .appHogTool($0, hog.name) } ?? .appHog(hog.name)), lang: s.lang)
                        // Apparaît une fois la place faite, pour ne pas passer sur la pression thermique.
                        .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.2)), removal: .opacity.animation(.easeOut(duration: 0.1))))
                }
            }

            Divider()

            HStack(alignment: .top, spacing: 10) {
                Image(nsImage: pressureIcon(size: 40)).resizable().frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.t(.pressure)).font(.caption).foregroundStyle(.secondary)
                    Text(s.t(monitor.pressure.label)).font(.headline)
                    Text(s.t(monitor.pressure.tip)).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
        }
        .animation(.easeOut(duration: 0.25), value: monitor.hog?.id)
        .padding(20).frame(width: 300)
    }
}

struct SettingsView: View {
    @ObservedObject var s = Settings.shared

    var body: some View {
        Form {
            Section(s.t(.sectionDisplay)) {
                Picker(s.t(.unit), selection: $s.unit) {
                    Text("°C").tag(TempUnit.celsius)
                    Text("°F").tag(TempUnit.fahrenheit)
                }.pickerStyle(.segmented)
                Picker(s.t(.barStyle), selection: $s.barStyle) {
                    Text(s.t(.barIconTemp)).tag(BarStyle.iconAndTemp)
                    Text(s.t(.barTempOnly)).tag(BarStyle.tempOnly)
                    Text(s.t(.barIconOnly)).tag(BarStyle.iconOnly)
                }
                Picker(s.t(.interval), selection: $s.interval) {
                    ForEach([1, 3, 5, 10], id: \.self) { Text(L.seconds($0).text(s.lang)).tag($0) }
                }.pickerStyle(.segmented)
                Toggle(s.t(.showSwap), isOn: $s.showSwap)
            }
            Section(s.t(.sectionGeneral)) {
                Picker(s.t(.language), selection: $s.language) {
                    Text(s.t(.langSystem)).tag(AppLanguage.system)
                    Text("English").tag(AppLanguage.en)
                    Text("Français").tag(AppLanguage.fr)
                }
                Toggle(s.t(.launchAtLogin), isOn: Binding(get: { s.launchAtLogin }, set: { s.setLaunchAtLogin($0) }))
                if let m = s.loginMessage { Text(s.t(m)).font(.caption).foregroundStyle(.orange) }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
        .safeAreaInset(edge: .bottom) {
            Text(s.t(.sourceHint)).font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.bottom, 12).padding(.horizontal, 20)
        }
    }
}

struct AboutView: View {
    @ObservedObject var s = Settings.shared

    var body: some View {
        VStack(spacing: 6) {
            FlameLogo().frame(width: 112, height: 112)
            Text("Hot +").font(.system(size: 28, weight: .bold, design: .rounded)).padding(.top, 4)
            Text(s.t(.byline)).font(.callout).foregroundStyle(.secondary)
            Text(s.t(.aboutText)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
            Text(s.t(.openSource)).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Link(s.t(.github), destination: repoURL).padding(.top, 10)
        }
        .padding(.horizontal, 32).padding(.vertical, 28).frame(width: 360)
    }
}
