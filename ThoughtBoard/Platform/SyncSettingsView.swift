import CoreImage.CIFilterBuiltins
import SwiftUI
#if os(iOS)
import VisionKit
#endif

struct SyncSettingsView: View {
    let sync: BoardSyncSession
    @Environment(\.dismiss) private var dismiss
    @State private var code: String?
    @State private var showsScanner = false
    @State private var confirmsDisconnect = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Label(sync.state, systemImage: sync.paired ? "iphone.and.arrow.forward" : "iphone")
                        .font(.headline)
                    if let last = sync.lastSync {
                        LabeledContent("最近同步", value: last.formatted(date: .abbreviated, time: .shortened))
                    }
                    if sync.hasPendingChanges { Text("有已保存的修改等待同步").foregroundStyle(.secondary) }
                    if sync.state == "两边已有资料，尚未合并" {
                        Text("两边的资料都已保留。请先确认使用哪个库作为首次同步来源。")
                    }
                    if let error { Text(error).foregroundStyle(.red) }
                    pairingControls
                    if sync.remoteConflictCount > 0 {
                        Text("Mac 上有 \(sync.remoteConflictCount) 条同步冲突，打开 Mac 的同步面板处理。")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(sync.conflicts) { conflict in conflictRow(conflict) }
                    if sync.paired {
                        Button("解除配对", role: .destructive) { confirmsDisconnect = true }
                    }
                }
                .frame(maxWidth: 460, alignment: .leading)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("局域网同步")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .confirmationDialog("解除配对？", isPresented: $confirmsDisconnect, titleVisibility: .visible) {
            Button("解除配对", role: .destructive) { perform { try sync.disconnect(); code = nil } }
        } message: { Text("这台设备上的项目、念头和草稿会保留。") }
#if os(iOS)
        .sheet(isPresented: $showsScanner) {
            NavigationStack {
                PairingScanner { scanned in
                    showsScanner = false
                    perform { try sync.pairPhone(with: scanned) }
                } failed: { failure in
                    showsScanner = false
                    error = failure.localizedDescription
                }
                .navigationTitle("扫描 Mac 配对码")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { showsScanner = false } } }
            }
        }
#endif
    }

    /// 只在确实要配对时出示二维码；错误时保留本机数据与状态。
    @ViewBuilder private var pairingControls: some View {
        if sync.host {
            if let code, let image = qrImage(code) {
                VStack(alignment: .leading, spacing: 10) {
                    Image(decorative: image, scale: 1).interpolation(.none).resizable()
                        .frame(width: 176, height: 176).padding(14).background(.white)
                        .accessibilityLabel("iPhone 配对二维码")
                    Text("在同一局域网打开 iPhone 小念头，进入「局域网同步」扫码。")
                        .foregroundStyle(.secondary)
                    Button("隐藏配对码") { self.code = nil }
                }
            } else {
                Button("显示 iPhone 配对码") { perform { code = try sync.pairingCode() } }
                    .buttonStyle(.borderedProminent)
            }
        } else if sync.paired {
            Button("立即同步") { sync.synchronize() }
        } else {
#if os(iOS)
            Button("扫描 Mac 配对码") {
                if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                    showsScanner = true
                } else {
                    error = "此设备暂时无法使用相机扫码。请核对相机权限后重试。"
                }
            }
            .buttonStyle(.borderedProminent)
#endif
        }
    }

    private func conflictRow(_ conflict: BoardSyncConflict) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("需要选择保留的版本").font(.headline)
            Text("当前版本").font(.caption).foregroundStyle(.secondary)
            Text(conflict.summaries.current).textSelection(.enabled)
            Text("另一份修改").font(.caption).foregroundStyle(.secondary)
            Text(conflict.summaries.incoming).textSelection(.enabled)
            ViewThatFits(in: .horizontal) {
                HStack { conflictActions(conflict) }
                VStack(alignment: .leading) { conflictActions(conflict) }
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private func conflictActions(_ conflict: BoardSyncConflict) -> some View {
        Button("保留当前") { perform { try sync.resolve(conflict, choice: .keepCurrent) } }
        Button("采用修改") { perform { try sync.resolve(conflict, choice: .useIncoming) } }
        if conflict.allowsCopy {
            Button("另存一条") { perform { try sync.resolve(conflict, choice: .keepBoth) } }
        }
    }

    private func qrImage(_ code: String) -> CGImage? {
        let generator = CIFilter.qrCodeGenerator()
        generator.message = Data(code.utf8)
        guard let output = generator.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }

    private func perform(_ operation: () throws -> Void) {
        error = nil
        do { try operation() } catch { self.error = error.localizedDescription }
    }
}

#if os(iOS)
private struct PairingScanner: UIViewControllerRepresentable {
    let scanned: (String) -> Void
    let failed: (Error) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(scanned: scanned) }

    /// 用系统扫码视图，不保存相机画面或二维码内容。
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let controller = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                   recognizesMultipleItems: false, isHighlightingEnabled: true)
        controller.delegate = context.coordinator
        Task { @MainActor in
            do { try controller.startScanning() } catch { failed(error) }
        }
        return controller
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.stopScanning()
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let scanned: (String) -> Void
        var completed = false

        init(scanned: @escaping (String) -> Void) { self.scanned = scanned }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            guard !completed else { return }
            for item in addedItems {
                if case .barcode(let barcode) = item, let value = barcode.payloadStringValue,
                   value.hasPrefix("xiaoniantou-sync-v1:") {
                    completed = true
                    scanned(value)
                    return
                }
            }
        }
    }
}
#endif
