import SwiftUI

struct MobileDataSheet: View {
    @ObservedObject var simulator: LocationSimulator

    var body: some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
                .onTapGesture {
                    if simulator.mobileDataStep == .prompt || simulator.mobileDataStep == .readyTurnAirplaneOff {
                        simulator.cancelMobileDataMode()
                    }
                }

            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Image(systemName: headerIcon)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(headerColor)
                    Text(headerTitle)
                        .font(.title3.bold())
                    Spacer()
                    Button {
                        simulator.cancelMobileDataMode()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.subheadline.bold())
                            .foregroundStyle(.secondary)
                            .frame(width: 30, height: 30)
                            .background(Color.secondary.opacity(0.18), in: Circle())
                    }
                }

                if simulator.mobileDataStep == .prompt {
                    Text("Beta")
                        .font(.caption.bold())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .foregroundStyle(.blue)
                        .overlay(Capsule().strokeBorder(.blue.opacity(0.6), lineWidth: 1))

                    Text("This iPhone is on mobile data, not Wi-Fi, and iOS doesn't accept new Loopback connections then.")
                        .font(.subheadline)
                        .foregroundStyle(.primary)

                    Text("Mobile Data Mode works around that with Airplane Mode: turn it on while PinDrop connects, and off again once connected. PinDrop tells you when.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "wifi")
                            .foregroundStyle(.green)
                        Text("Wi-Fi is the stable way, and the safer one. To use it, turn on Wi-Fi and try again.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 2)

                    VStack(spacing: 10) {
                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                simulator.confirmMobileDataMode()
                            }
                        } label: {
                            Label("Try Mobile Data Mode", systemImage: "airplane")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)

                        Button {
                            simulator.cancelMobileDataMode()
                        } label: {
                            Label("Use Wi-Fi Instead", systemImage: "wifi")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                    }
                    .padding(.top, 4)
                } else if simulator.mobileDataStep == .waitingForAirplaneOn {
                    HStack(spacing: 14) {
                        Image(systemName: "airplane.circle.fill")
                            .font(.system(size: 42))
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Turn Airplane Mode ON")
                                .font(.headline)
                            Text("Swipe down Control Center and enable Airplane Mode. PinDrop will connect automatically.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 6)

                    Button("Cancel", role: .cancel) {
                        simulator.cancelMobileDataMode()
                    }
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity)
                } else if simulator.mobileDataStep == .connectingInAirplane {
                    HStack(spacing: 14) {
                        ProgressView()
                            .scaleEffect(1.3)
                            .frame(width: 42, height: 42)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Connecting…")
                                .font(.headline)
                            Text("Keep Airplane Mode ON for a moment while PinDrop opens the loopback tunnel.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 6)
                } else if simulator.mobileDataStep == .readyTurnAirplaneOff {
                    HStack(spacing: 14) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 42))
                            .foregroundStyle(.green)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Connected!")
                                .font(.headline)
                            Text("You can turn Airplane Mode OFF now. The open session will keep working on mobile data.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 6)

                    Button {
                        simulator.cancelMobileDataMode()
                    } label: {
                        Text("Done")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .controlSize(.large)
                }
            }
            .padding(22)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(.white.opacity(0.18), lineWidth: 0.8)
            )
            .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
            .padding(.horizontal, 20)
        }
        .transition(.opacity.combined(with: .scale(scale: 0.95)))
    }

    private var headerIcon: String {
        switch simulator.mobileDataStep {
        case .prompt, .none: return "antenna.radiowaves.left.and.right"
        case .waitingForAirplaneOn: return "airplane"
        case .connectingInAirplane: return "bolt.fill"
        case .readyTurnAirplaneOff: return "checkmark.seal.fill"
        }
    }

    private var headerColor: Color {
        switch simulator.mobileDataStep {
        case .prompt, .none: return .blue
        case .waitingForAirplaneOn: return .orange
        case .connectingInAirplane: return .cyan
        case .readyTurnAirplaneOff: return .green
        }
    }

    private var headerTitle: String {
        switch simulator.mobileDataStep {
        case .prompt, .none: return "Try Mobile Data Mode?"
        case .waitingForAirplaneOn: return "Mobile Data Mode"
        case .connectingInAirplane: return "Opening Tunnel"
        case .readyTurnAirplaneOff: return "Ready for Mobile Data"
        }
    }
}
