import SwiftUI

struct ContentView: View {
    @StateObject private var server = MultiTCPServer()

    var body: some View {
        VStack(spacing: 12) {
            Text(server.statusLine).font(.headline)

            List {
                Section(header: Text("Active utun listeners (5050 = receive, 5051 = send 64 MiB)")) {
                    if server.listeners.isEmpty {
                        Text("Waiting for utun IPv6 (::1) interfaces…")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(server.listeners) { l in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(l.iface.name).font(.headline).monospaced()
                                    Text(l.iface.ipDisplay).font(.subheadline).foregroundStyle(.secondary)
                                    Text(l.status).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Stop") { server.stopListener(id: l.id) }
                                    .buttonStyle(.bordered)
                            }
                        }
                    }
                }

                Section(header: Text("Completed Connections")) {
                    if server.records.isEmpty {
                        Text("No transfers yet. Send to 5050 to upload, or connect to 5051 to download 64 MiB from this device.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(server.records) { rec in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(rec.formattedMBps).font(.headline).monospaced()
                                    Spacer()
                                    Text(rec.when, style: .time).foregroundStyle(.secondary)
                                }
                                Text(rec.peer).font(.subheadline).lineLimit(1)
                                HStack(spacing: 16) {
                                    Label(rec.formattedBytes, systemImage: "externaldrive")
                                    Label(rec.formattedDuration, systemImage: "timer")
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)

            HStack {
                Button("Rescan") { server.refresh() }
                Button(role: .destructive) { server.stopAll() } label: { Text("Stop All") }
                Spacer()
                Button(role: .destructive) { server.clearLog() } label: { Label("Clear Log", systemImage: "trash") }
                    .disabled(server.records.isEmpty)
            }
            .padding(.horizontal)
        }
        .navigationTitle("TCP Throughput")
    }
}
