import SwiftUI

struct Choose: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(Provider.all) { p in NavigationLink(p.name, value: p) }
                .modifier(Floor())
                .navigationTitle("接哪一家").navigationBarTitleDisplayMode(.inline)
                .navigationDestination(for: Provider.self) { p in Connect(provider: p, done: { dismiss() }) }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
        }
    }
}

struct Connect: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    let provider: Provider
    var done: (() -> Void)?

    @State private var key = ""
    @State private var address = ""
    @State private var proxy = ""
    @State private var trouble: Trouble?
    @State private var trying = false
    @State private var linked = false

    private var ready: Bool { !key.isEmpty && !(provider.own && address.isEmpty) && !trying }
    private var stuck: Bool { trouble == .road && (provider.abroad || provider.own) }

    var body: some View {
        Form {
            if provider.own { Section { field("地址", $address) } }
            Section {
                HStack {
                    SecureField("密钥", text: $key).onSubmit(go)
                    if key.isEmpty {
                        PasteButton(payloadType: String.self) { got in
                            Task { @MainActor in
                                key = (got.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                                go()
                            }
                        }
                        .buttonBorderShape(.capsule)
                    }
                }
            } footer: {
                if let t = trouble {
                    Text(t.words).foregroundStyle(.red)
                } else if let u = URL(string: provider.keys) {
                    Link("去 \(provider.name) 拿密钥", destination: u).font(.subheadline)
                }
            }
            if stuck {
                Section("换条路") { Label("打开手机上的 VPN，再回来", systemImage: "iphone") }
                Section { field("代理地址", $proxy) } footer: { Text("只有这个 app 走这里") }
                if !provider.own { Section { field("中转地址", $address) } }
            }
        }
        .modifier(Floor())
        .navigationTitle(provider.name).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if done == nil { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
            ToolbarItem(placement: .confirmationAction) { if trying { ProgressView() } else { Button("接上", action: go).disabled(!ready) } }
        }
        .animation(.smooth, value: trouble)
        .onChange(of: phase) { if phase == .active, stuck { go() } }      // 开好 VPN 回来，自己再试
        .onAppear { proxy = Keychain.read(provider.id + ".proxy") }
        .sensoryFeedback(.success, trigger: linked)
    }

    private func field(_ name: String, _ text: Binding<String>) -> some View {
        TextField(name, text: text).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().onSubmit(go)
    }

    private func go() {
        guard ready else { return }
        trying = true
        Task {
            defer { trying = false }
            do {
                try await home.connect(provider, key: key, address: address, proxy: proxy)
                trouble = nil
                linked = true
                if let done { done() } else { dismiss() }
            } catch { trouble = Trouble(error) }
        }
    }
}
