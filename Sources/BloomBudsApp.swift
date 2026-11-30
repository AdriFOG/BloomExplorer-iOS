import SwiftUI

@main struct BloomBudsApp: App {
    @StateObject private var lab = BluetoothLab()
    var body: some Scene { WindowGroup { HomeView().environmentObject(lab) } }
}
struct HomeView: View {
    @EnvironmentObject private var lab: BluetoothLab
    var body: some View {
        TabView {
            NavigationStack {
                List {
                    Section {
                        VStack(spacing: 12) {
                            Image(systemName: "earbuds").font(.system(size: 64, weight: .light)).foregroundStyle(.teal)
                            Text("Redmi Buds 6 Pro").font(.title2.bold())
                            Label(lab.status, systemImage: lab.connected ? "checkmark.circle" : "antenna.radiowaves.left.and.right")
                                .font(.subheadline).foregroundStyle(.secondary)
                            Text(lab.battery.map { "Batería estándar: \($0)%" } ?? "Batería aún no disponible").font(.footnote)
                        }.frame(maxWidth: .infinity).padding(.vertical, 16)
                    }
                    Section("Conexión") {
                        Button(lab.scanning ? "Detener búsqueda" : "Buscar audífonos") { lab.scanning ? lab.stopScan() : lab.scan() }
                            .disabled(lab.connected)
                        ForEach(lab.candidates) { item in
                            Button { lab.connect(item) } label: {
                                HStack { Text(item.name); Spacer(); if item.rssi != 0 { Text("\(item.rssi) dBm").font(.caption).foregroundStyle(.secondary) } }
                            }.disabled(lab.connected)
                        }
                        Button("Desconectar", role: .destructive) { lab.disconnect() }
                    }
                    Section("Próximamente") {
                        Label("Batería por auricular", systemImage: "battery.75percent")
                        Label("Cancelación de ruido", systemImage: "waveform")
                        Label("Ecualizador", systemImage: "slider.horizontal.3")
                    }.foregroundStyle(.secondary)
                }.navigationTitle("BloomBuds")
            }.tabItem { Label("Audífonos", systemImage: "earbuds") }
            NavigationStack {
                List {
                    Section("Diagnóstico") {
                        Text("Alpha 1 · Solo lectura. Sin firmware ni cambios de configuración.").font(.subheadline)
                        Button("Consultar información RCSP") { lab.probe() }.disabled(!lab.ready || lab.probing)
                        if lab.probing { ProgressView("Esperando respuesta…") }
                        ShareLink(item: lab.export) { Label("Exportar log", systemImage: "square.and.arrow.up") }
                        Button("Limpiar log", role: .destructive) { lab.clearLog() }
                    }
                    Section("Consola") {
                        if lab.log.isEmpty { Text("Sin registros").foregroundStyle(.secondary) }
                        ForEach(Array(lab.log.enumerated()), id: \.offset) { _, line in Text(line).font(.system(.caption2, design: .monospaced)).textSelection(.enabled) }
                    }
                }.navigationTitle("BloomBuds Lab")
            }.tabItem { Label("Lab", systemImage: "flask") }
        }.tint(.teal)
    }
}
