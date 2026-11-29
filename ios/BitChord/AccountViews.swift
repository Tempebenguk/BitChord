import BitChordCore
import SwiftUI

struct SignInBanner: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Sign in to YouTube Music")
                    .font(.title2.weight(.heavy))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 8) {
                    Image("GoogleG")
                        .resizable()
                        .frame(width: 18, height: 18)
                        .accessibilityHidden(true)
                    Text("Sign in with Google")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.black)
                }
                .padding(.leading, 16)
                .padding(.trailing, 20)
                .padding(.vertical, 10)
                .background(Capsule().fill(.white))
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { WelcomeMesh() }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(PressScale())
        .padding(.horizontal, Metrics.gutter)
        .padding(.vertical, 8)
    }
}

private struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

struct WelcomeMesh: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let palettes: [[UInt32]] = [
        [0xFA2D48, 0x7B2FF7, 0xFF7A45, 0x2E1A8A],
        [0xFF4E8A, 0xFF9A3C, 0xE0245E, 0x6A1B9A],
        [0x1E88E5, 0x00BFA5, 0x5E35B1, 0x0D47A1],
        [0x00C853, 0x00B8D4, 0x7C4DFF, 0x1A237E],
        [0xD500F9, 0xFF4081, 0x651FFF, 0x4A148C],
        [0xFFB300, 0xFF5252, 0xF06292, 0x6D2E46],
    ]
    private static let cycle: TimeInterval = 8

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let time = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            let colors = Self.colors(at: time)
            if #available(iOS 18.0, *) {
                MeshGradient(
                    width: 3,
                    height: 3,
                    points: Self.points(at: time),
                    colors: [
                        colors[0], colors[1], colors[2],
                        colors[3], colors[0], colors[1],
                        colors[2], colors[3], colors[0],
                    ]
                )
            } else {
                LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .overlay(Color.black.opacity(0.18))
        .accessibilityHidden(true)
    }

    private static func colors(at time: TimeInterval) -> [Color] {
        let position = time / cycle
        let index = Int(position) % palettes.count
        let next = (index + 1) % palettes.count
        let blend = smooth(position - floor(position))
        return (0..<4).map { mix(palettes[index][$0], palettes[next][$0], blend) }
    }

    private static func points(at time: TimeInterval) -> [SIMD2<Float>] {
        let drift = { (phase: Double) in Float(0.5 + 0.18 * sin(time / 6 * .pi * 2 + phase)) }
        return [
            [0, 0], [drift(0), 0], [1, 0],
            [0, drift(1.3)], [drift(2.1), drift(0.7)], [1, drift(2.9)],
            [0, 1], [drift(4.2), 1], [1, 1],
        ]
    }

    private static func smooth(_ t: Double) -> Double {
        let eased = max(0, min(1, (t - 0.7) / 0.3))
        return eased * eased * (3 - 2 * eased)
    }

    private static func mix(_ from: UInt32, _ to: UInt32, _ amount: Double) -> Color {
        func channel(_ value: UInt32, _ shift: UInt32) -> Double { Double((value >> shift) & 0xFF) / 255 }
        func lerp(_ shift: UInt32) -> Double { channel(from, shift) + (channel(to, shift) - channel(from, shift)) * amount }
        return Color(red: lerp(16), green: lerp(8), blue: lerp(0))
    }
}

struct AvatarButton: View {
    @Environment(AccountStore.self) private var accounts
    @State private var showsAccount = false

    var body: some View {
        Button { showsAccount = true } label: {
            Group {
                if let photo = accounts.account?.photoURL {
                    AsyncImage(url: photo) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Color(uiColor: .secondarySystemFill)
                    }
                } else {
                    Image(systemName: "person.crop.circle.fill")
                        .resizable()
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 32, height: 32)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(Color.primary.opacity(0.15)))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Account")
        .sheet(isPresented: $showsAccount) {
            AccountSheet()
                .presentationDetents([.medium, .large])
        }
    }
}

struct AccountSheet: View {
    @Environment(AccountStore.self) private var accounts
    @Environment(\.dismiss) private var dismiss
    @State private var showsLogin = false
    @State private var confirmsSignOut = false

    var body: some View {
        NavigationStack {
            List {
                if accounts.isSignedIn {
                    Section {
                        HStack(spacing: 14) {
                            AsyncImage(url: accounts.account?.photoURL) { image in
                                image.resizable().scaledToFill()
                            } placeholder: {
                                Image(systemName: "person.crop.circle.fill")
                                    .resizable()
                                    .foregroundStyle(.secondary)
                            }
                            .frame(width: 56, height: 56)
                            .clipShape(Circle())
                            .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(accounts.account?.name ?? String(localized: "Google account"))
                                    .font(.bcTitle)
                                if let email = accounts.account?.email, !email.isEmpty {
                                    Text(email)
                                        .font(.bcBody)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                        .accessibilityElement(children: .combine)
                    } footer: {
                        Text("Home and recommendations now come from this account.")
                    }
                    Section {
                        Button("Sign out", role: .destructive) { confirmsSignOut = true }
                    }
                } else {
                    Section {
                        SignInBanner { showsLogin = true }
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    } footer: {
                        Text("Signing in brings your own Home and recommendations from YouTube Music.")
                    }
                }
            }
            .navigationTitle("Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog("Sign out of YouTube Music?", isPresented: $confirmsSignOut, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) {
                    Task { await accounts.signOut() }
                }
            }
            .sheet(isPresented: $showsLogin) {
                LoginView()
            }
        }
    }
}
