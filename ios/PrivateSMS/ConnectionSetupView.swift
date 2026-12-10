import SwiftUI
import UIKit
import CoreImage.CIFilterBuiltins

private typealias ViewState<Value> = SwiftUI.State<Value>

struct ConnectionImportView: View {
    @ObservedObject var model: InboxModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @ViewState<String> private var input = ""
    @ViewState<SetupPayload.ConnectionInfo?> private var candidate = nil
    @ViewState<Bool> private var consent = false
    @ViewState<Bool> private var scanning = false
    @ViewState<String?> private var localError = nil
    @ViewState<Bool> private var connected = false

    var body: some View {
        Form {
            if connected {
                Section {
                    Label("收件箱已连接", systemImage: "checkmark.circle.fill").foregroundStyle(.teal)
                    Text(model.endpoint).font(.footnote)
                }
                SetupStepsSection(model: model)
                Section { Button("完成") { dismiss() } }
            } else {
                if model.isDisconnecting {
                    Section {
                        ProgressView("正在完成旧连接解绑…")
                        Text("本机连接信息已移除。解绑结束后即可连接其他收件箱。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section {
                    Button("扫描私人连接二维码", systemImage: "qrcode.viewfinder") { scanning = true }
                    SecureField("粘贴私人连接码", text: $input)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onChange(of: input) { _, value in
                            if value.isEmpty { candidate = nil; consent = false; localError = nil }
                            else { read(value) }
                        }
                    PasteButton(payloadType: String.self) { values in
                        guard let value = values.first else { return }
                        guard value.utf8.count <= SetupPayload.maximumTextBytes else {
                            candidate = nil; consent = false; localError = SetupPayload.Invalid.connection.localizedDescription; return
                        }
                        if input == value { read(value) } else { input = value }
                    }.labelStyle(.titleAndIcon)
                    Button("读取连接码") { read(input) }.disabled(input.isEmpty)
                } header: { Text("从可信管理员或旧接收端获取") } footer: {
                    Text("此二维码包含读取短信的长期凭据。只在本机解析；请勿上传到二维码网站、公开聊天或工单。发送端配对码不能用于这里。")
                }.disabled(model.isDisconnecting || model.isConnecting)
                if let candidate {
                    Section("核对目标服务") {
                        Text(candidate.endpoint).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                        Text("读取令牌已识别，将在确认后发送给上方服务验证并保存到本机钥匙串。请独立核对域名；二维码本身不能证明服务可信。")
                            .font(.footnote).foregroundStyle(.secondary)
                        if model.hasConnection {
                            Text("验证成功后会替换本机当前连接；原账户及发送端配对不会删除。")
                                .font(.footnote).foregroundStyle(.orange)
                        }
                        Toggle("我信任此服务并同意连接", isOn: $consent)
                        Button(model.isDisconnecting ? "正在结束旧连接…" : (model.isConnecting ? "正在验证…" : "验证并连接")) {
                            Task {
                                if await model.connect(endpoint: candidate.endpoint, token: candidate.readToken) {
                                    clear(); connected = true
                                }
                            }
                        }.disabled(!consent || model.isConnecting || model.isDisconnecting)
                    }
                }
                if let error = localError ?? model.error {
                    Section { Text(error).foregroundStyle(.orange).font(.footnote) }
                }
                Section { Text("没有连接码？请在设置中展开“手动填写服务地址和令牌”。")
                    .font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(connected ? "完成首次设置" : "快速连接")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $scanning) {
            ConnectionScannerView { value in
                scanning = false
                read(value)
            }
        }
        .onDisappear { clear() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { scanning = false; clear() }
        }
        .onChange(of: model.isUnlocked) { _, unlocked in if !unlocked { scanning = false; clear() } }
    }

    private func read(_ text: String) {
        candidate = nil; consent = false
        do {
            guard text.utf8.count <= SetupPayload.maximumTextBytes else { throw SetupPayload.Invalid.connection }
            candidate = try SetupPayload.parseConnection(text.trimmingCharacters(in: .whitespacesAndNewlines))
            localError = nil
        }
        catch { localError = SetupPayload.Invalid.connection.localizedDescription }
    }
    private func clear() { input = ""; candidate = nil; consent = false; localError = nil }
}

struct SetupStepsSection: View {
    @ObservedObject var model: InboxModel
    var body: some View {
        Section("接下来完成两步") {
            Label(model.notificationsReady ? "1 · 通知已就绪" : "1 · 开启本机通知", systemImage: model.notificationsReady ? "checkmark.circle.fill" : "bell.badge")
            if !model.notificationsReady {
                Text(model.notificationStatus).font(.footnote).foregroundStyle(.secondary)
                Button("开启／重新注册通知") { Task { await model.registerNotifications(requestPermission: true) } }
                Button("打开系统通知设置") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                if model.status?.apnsConfigured == false {
                    Text("服务端尚未配置推送。可先配对并打开应用同步，请联系服务管理员完成推送配置。")
                        .font(.footnote).foregroundStyle(.orange)
                }
            }
            Label(model.profile?.androidPaired == true ? "2 · 发送端已配对" : "2 · 配对发送端", systemImage: model.profile?.androidPaired == true ? "checkmark.circle.fill" : "qrcode")
            NavigationLink(model.profile?.androidPaired == true ? "查看发送端与测试步骤" : "生成发送端配对二维码") { SenderDevicesView(model: model) }
            Text("配对后，在发送端允许短信权限并开启转发，发送一条客户端测试消息，确认本机能收到提醒。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}

struct SetupGuideView: View {
    @ObservedObject var model: InboxModel
    var body: some View {
        Form {
            Section { Label("已连接 \(model.endpoint)", systemImage: "checkmark.shield") }
            SetupStepsSection(model: model)
        }
        .navigationTitle("连接后的设置").navigationBarTitleDisplayMode(.inline)
        .task { await model.refreshProfile() }
    }
}

struct ConnectionTransferView: View {
    @ObservedObject var model: InboxModel
    @Environment(\.scenePhase) private var scenePhase
    @ViewState<Bool> private var confirm = false
    @ViewState<String?> private var payload = nil
    @ViewState<Bool> private var copied = false
    @ViewState<String?> private var localError = nil
    @ViewState<Int?> private var clipboardChange = nil

    var body: some View {
        Form {
            Section {
                Text("在新接收端打开“扫描私人连接二维码”，只向你信任的设备展示。")
                Text("这不是一次性迁移码：它包含当前账户的长期读取令牌，拿到它的人可以访问短信。显示或复制不会让旧令牌失效。")
                    .font(.footnote).foregroundStyle(.orange)
                Text("同一账户仅支持一台推送接收端。新设备验证成功后，请在旧设备设置中“仅断开本机”，避免两台设备反复切换推送。旧设备的 Apple 登录绑定不会自动转移。通过 Apple 再次登录或退出可能更新账户令牌，此前保存的连接码也会失效。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let payload {
                Section("私人连接信息 · 请勿截图或公开") {
                    if let image = LocalQRCode.image(payload) {
                        Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
                            .frame(maxWidth: 250, maxHeight: 250).padding(12).background(.white)
                            .accessibilityLabel("包含私人账户凭据的连接二维码")
                    }
                    Text(model.endpoint).font(.footnote)
                    Button(copied ? "已复制，90 秒后过期" : "复制私人连接码") {
                        UIPasteboard.general.setItems([["public.utf8-plain-text": payload]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(90)])
                        clipboardChange = UIPasteboard.general.changeCount; copied = true
                    }
                    Button("隐藏连接信息") { clear() }
                }
            } else {
                Section { Button("显示换机连接信息") { confirm = true } }
            }
            if let localError { Section { Text(localError).foregroundStyle(.orange).font(.footnote) } }
        }
        .navigationTitle("换机连接信息").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("显示账户长期凭据？", isPresented: $confirm, titleVisibility: .visible) {
            Button("确认，仅向我的新设备展示") {
                do { payload = try model.connectionTransferPayload(); localError = nil }
                catch { localError = "无法读取连接信息，请解锁收件箱后重试。" }
            }
        } message: { Text("请确认周围无人窥视，切勿通过公共二维码识别服务处理。离开此页或进入后台时会隐藏并清理本页复制的内容。") }
        .onDisappear { clear() }
        .onChange(of: scenePhase) { _, phase in if phase == .background { clear() } }
        .onChange(of: model.isUnlocked) { _, unlocked in if !unlocked { clear() } }
    }
    private func clear() {
        payload = nil; copied = false; confirm = false
        if let change = clipboardChange, UIPasteboard.general.changeCount == change { UIPasteboard.general.items = [] }
        clipboardChange = nil
    }
}

enum LocalQRCode {
    static func image(_ payload: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: image)
    }
}
