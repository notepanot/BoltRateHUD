import SwiftUI
import ReplayKit
import AVFoundation

struct ContentView: View {
    @ObservedObject var controller: PiPHUDController
    @State private var goodRateText: String = ""
    @State private var fairRateText: String = ""
    @State private var showingSampleInput = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    // Live AVSampleBufferDisplayLayer host (must stay in view hierarchy for PiP)
                    PiPPreviewHostView(displayLayer: controller.displayLayer) {
                        controller.attachLayerIfNeeded()
                    }
                        .frame(height: 195)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(Color.white.opacity(0.12), lineWidth: 1)
                        )
                        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                        .listRowBackground(Color.clear)
                } header: {
                    Text("ตัวอย่างหน้าต่างลอย (PiP HUD)")
                }

                Section {
                    HStack {
                        Label("แชร์หน้าจออ่านใบงาน", systemImage: controller.isBroadcastActive ? "record.circle.fill" : "record.circle")
                            .foregroundStyle(controller.isBroadcastActive ? .green : .primary)
                        Spacer()
                        BroadcastPickerRepresentable(extensionBundleID: AppGroupStore.broadcastExtensionBundleID)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityElement(children: .combine)

                    Button {
                        if controller.isPiPActive {
                            controller.stopPiP()
                        } else {
                            controller.startPiP()
                        }
                    } label: {
                        HStack {
                            Label(
                                controller.isPiPActive ? "ปิดหน้าต่างลอย (PiP)" : "เปิดหน้าต่างลอย (PiP)",
                                systemImage: controller.isPiPActive ? "pip.exit" : "pip.enter"
                            )
                            Spacer()
                            Text(controller.isPiPActive ? "กำลังทำงาน" : (controller.isPiPPossible ? "พร้อมเปิด" : "กำลังเตรียม..."))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(controller.isPiPActive ? .green : (controller.isPiPPossible ? .blue : .secondary))
                        }
                    }
                    .frame(minHeight: 44)
                } header: {
                    Text("ขั้นตอนเริ่มใช้งาน (ทำ 2 ขั้นก่อนเปิด Bolt)")
                } footer: {
                    Text("1. แตะปุ่มวงกลมเพื่อเริ่มแชร์หน้าจอ (เลือก BoltRate Broadcast)\n2. กด 'เปิดหน้าต่างลอย (PiP)' แล้วสลับไปแอป Bolt Driver ได้เลย")
                }

                Section("เกณฑ์ความคุ้มค่า (บาท/กม.)") {
                    HStack {
                        Label("คุ้มมาก (เขียว) ≥", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Spacer()
                        TextField("10.0", text: $goodRateText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                            .onChange(of: goodRateText) { _, _ in applyThresholds() }
                    }

                    HStack {
                        Label("พอใช้ (เหลือง) ≥", systemImage: "minus.circle.fill")
                            .foregroundStyle(.orange)
                        Spacer()
                        TextField("7.0", text: $fairRateText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                            .onChange(of: fairRateText) { _, _ in applyThresholds() }
                    }
                }

                Section("ทดสอบระบบ") {
                    Button {
                        let sample = BoltOfferSnapshot(
                            fareTHB: 45.20,
                            pickupKm: 0.4,
                            dropoffKm: 3.2,
                            pickupMinutes: 1,
                            dropoffMinutes: 8
                        )
                        controller.injectSampleOffer(sample)
                    } label: {
                        Label("จำลองใบงานตัวอย่าง (฿45.20 / 3.6 km = 12.56)", systemImage: "sparkles")
                    }

                    Button(role: .destructive) {
                        controller.clearOffer()
                    } label: {
                        Label("ล้างค่าใบงานล่าสุด", systemImage: "trash")
                    }
                }

                if let errorMessage = controller.errorMessage {
                    Section("แจ้งเตือนระบบ") {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("BoltRate HUD")
            .onAppear {
                goodRateText = String(format: "%.1f", controller.thresholds.goodRate)
                fairRateText = String(format: "%.1f", controller.thresholds.fairRate)
                controller.refreshFromAppGroup()
            }
        }
    }

    private func applyThresholds() {
        let good = Double(goodRateText) ?? controller.thresholds.goodRate
        let fair = Double(fairRateText) ?? controller.thresholds.fairRate
        controller.updateThresholds(RateThresholds(goodRate: good, fairRate: min(fair, good)))
    }
}

// MARK: - UIKit Bridges

private struct PiPPreviewHostView: UIViewRepresentable {
    let displayLayer: AVSampleBufferDisplayLayer
    let onReady: () -> Void

    func makeUIView(context: Context) -> LayerHostUIView {
        LayerHostUIView(displayLayer: displayLayer, onReady: onReady)
    }

    func updateUIView(_ uiView: LayerHostUIView, context: Context) {
        uiView.setNeedsLayout()
    }
}

private final class LayerHostUIView: UIView {
    private let displayLayer: AVSampleBufferDisplayLayer
    private let onReady: () -> Void

    init(displayLayer: AVSampleBufferDisplayLayer, onReady: @escaping () -> Void) {
        self.displayLayer = displayLayer
        self.onReady = onReady
        super.init(frame: .zero)
        backgroundColor = UIColor(red: 13/255, green: 20/255, blue: 18/255, alpha: 1)
        layer.addSublayer(displayLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            onReady()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        displayLayer.frame = bounds
        if !bounds.isEmpty {
            onReady()
        }
    }
}

private struct BroadcastPickerRepresentable: UIViewRepresentable {
    let extensionBundleID: String

    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        picker.preferredExtension = extensionBundleID
        picker.showsMicrophoneButton = false
        for subview in picker.subviews {
            if let button = subview as? UIButton {
                button.imageView?.tintColor = UIColor.systemGreen
            }
        }
        return picker
    }

    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {}
}
