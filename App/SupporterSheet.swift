import SwiftUI
import UIKit

struct SupporterSheet: View {
    @ObservedObject var pro: ProManager
    @ObservedObject var toast: ToastCenter
    let highlighted: ProFeature?
    @Environment(\.dismiss) private var dismiss

    @State private var keyInput = ""
    @State private var selectedMethod = 0 // 0 UPI, 1 Crypto

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    // Header orb
                    VStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(LinearGradient(colors: [.orange, .pink], startPoint: .topLeading, endPoint: .bottomTrailing).opacity(0.2))
                                .frame(width: 96, height: 96)
                            Image(systemName: pro.isSupporter ? "heart.fill" : "sparkles")
                                .font(.system(size: 40, weight: .semibold))
                                .foregroundStyle(LinearGradient(colors: [.orange, .pink], startPoint: .topLeading, endPoint: .bottomTrailing))
                        }
                        Text(pro.isSupporter ? "You're a PinDrop Supporter" : "Support PinDrop")
                            .font(.title.bold())
                        Text(pro.isSupporter
                             ? "Thank you! All supporter perks are unlocked on this iPhone."
                             : "Core teleporting, pairing, VPN, and basic routes stay free forever. Donations help keep PinDrop updated and unlock bonus perks.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, 8)

                    // Perks list
                    VStack(spacing: 10) {
                        ForEach(ProFeature.allCases) { feature in
                            let isFocus = highlighted == feature
                            HStack(spacing: 12) {
                                Image(systemName: feature.icon)
                                    .font(.headline)
                                    .foregroundStyle(.white)
                                    .frame(width: 36, height: 36)
                                    .background(isFocus ? Color.pink : Color.orange, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(feature.title)
                                        .font(.subheadline.bold())
                                    Text(feature.summary)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if pro.isSupporter {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                }
                            }
                            .padding(12)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(isFocus ? Color.pink.opacity(0.6) : .white.opacity(0.18), lineWidth: isFocus ? 1.5 : 0.7)
                            )
                        }
                    }

                    if !pro.isSupporter {
                        // Donation methods
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Donate to Get a Supporter Key")
                                .font(.headline)

                            Picker("Method", selection: $selectedMethod) {
                                Text("UPI (India)").tag(0)
                                Text("Crypto").tag(1)
                            }
                            .pickerStyle(.segmented)

                            if selectedMethod == 0 {
                                upiCard
                            } else {
                                cryptoCard
                            }

                            Text("After donating, send your payment proof (UPI screenshot / UTR or Base tx hash) to my personal Discord from the server to receive your supporter key:")
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            Link(destination: URL(string: "https://discord.gg/aYRRA5cNsg")!) {
                                Label("Join Discord to Claim Key", systemImage: "bubble.left.and.bubble.right.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .tint(.indigo)
                        }
                        .padding(14)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))

                        // License key activation
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Already Have a Key?")
                                .font(.headline)
                            TextField("Enter supporter key", text: $keyInput)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                                .textFieldStyle(.roundedBorder)

                            Button {
                                Task {
                                    if await pro.redeem(key: keyInput) {
                                        toast.show("Supporter unlocked!", icon: "heart.fill")
                                    }
                                }
                            } label: {
                                HStack {
                                    if pro.isVerifying {
                                        ProgressView().tint(.white)
                                    }
                                    Text(pro.isVerifying ? "Checking…" : "Unlock Supporter Perks")
                                        .font(.headline)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                            .controlSize(.large)
                            .disabled(keyInput.trimmingCharacters(in: .whitespaces).isEmpty || pro.isVerifying)

                            if let status = pro.statusMessage {
                                Text(status)
                                    .font(.caption)
                                    .foregroundStyle(pro.isSupporter ? .green : .secondary)
                            }
                        }
                        .padding(14)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    } else {
                        Button("Remove Supporter Key", role: .destructive) {
                            pro.removeKey()
                            toast.show("Key removed", icon: "trash")
                        }
                        .padding(.top, 8)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 28)
            }
            .navigationTitle("PinDrop Supporter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var upiCard: some View {
        VStack(spacing: 10) {
            copyRow(label: "UPI ID", value: ProManager.upiID)
            if let url = ProManager.upiURL() {
                Link(destination: url) {
                    Label("Open UPI App (₹\(ProManager.suggestedAmountINR))", systemImage: "indianrupeesign.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .controlSize(.large)
            }
        }
    }

    private var cryptoCard: some View {
        VStack(spacing: 10) {
            copyRow(label: "USDC (Base Network)", value: ProManager.usdcBaseAddress)
            Text("Send only on the Base network. Share your transaction hash after sending to receive a supporter key.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func copyRow(label: String, value: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.caption).foregroundStyle(.secondary)
                Text(value)
                    .font(.caption.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Button {
                UIPasteboard.general.string = value
                toast.show("Copied \(label)", icon: "doc.on.doc.fill")
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.subheadline)
                    .padding(8)
                    .background(Color.secondary.opacity(0.14), in: Circle())
            }
            .buttonStyle(.borderless)
        }
        .padding(10)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }
}
