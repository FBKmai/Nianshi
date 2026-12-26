import Foundation
import SwiftUI

@MainActor
struct AISettingsView: View {
    @ObservedObject var service: AIService
    @State private var editing: EditorItem?
    @State private var operation: Operation?
    @State private var result: String?

    private struct EditorItem: Identifiable {
        let provider: AIProvider
        let existing: Bool
        var id: UUID { provider.id }
    }

    private enum Operation: Equatable { case test, refresh }

    var body: some View {
        Form {
            Section {
                Picker("当前供应商", selection: Binding(get: { service.configuration.activeID }, set: {
                    service.selectProvider($0)
                    result = nil
                })) {
                    Text("不使用 AI").tag(nil as UUID?)
                    ForEach(service.configuration.providers) { provider in
                        Text(provider.name).tag(Optional(provider.id))
                    }
                }
                .pickerStyle(.menu)
                VStack(alignment: .leading, spacing: 5) {
                    Text(service.isConfigured ? "已配置" : "未配置")
                    if !service.currentModel.isEmpty {
                        Text("默认模型：\(service.currentModel)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("当前配置")
            }

            Section {
                ForEach(service.configuration.providers) { provider in
                    Button {
                        editing = EditorItem(provider: provider, existing: true)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(provider.name)
                            Text(provider.api.label)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Menu {
                    ForEach(AIPreset.allCases) { preset in
                        Button(preset.label) { editing = EditorItem(provider: preset.makeProvider(), existing: false) }
                    }
                } label: {
                    Label("添加供应商", systemImage: "plus")
                }
            } header: {
                Text("供应商")
            } footer: {
                Text("轻点供应商以编辑地址、密钥和模型。只有当前供应商会接收整理请求。")
            }

            Section {
                Button("刷新模型列表") { run(.refresh) }
                    .disabled(operation != nil || service.configuration.activeID == nil)
                Button("测试连接") { run(.test) }
                    .disabled(operation != nil || service.configuration.activeID == nil)
                if let operation {
                    ProgressView(operation == .test ? "正在测试连接…" : "正在刷新模型…")
                }
                if let result { Text(result).foregroundStyle(.secondary) }
            } header: {
                Text("当前供应商操作")
            } footer: {
                Text("刷新会更新供应商返回的列表，并保留手填模型和默认模型。测试会向当前模型发送一条固定短消息，可能产生费用，不会发送你的条目。")
            }
        }
        .navigationTitle("AI 设置")
        .sheet(item: $editing, onDismiss: { result = nil }) { item in
            AIProviderEditor(service: service, provider: item.provider, existing: item.existing)
        }
    }

    private func run(_ action: Operation) {
        guard operation == nil else { return }
        operation = action
        result = nil
        Task { @MainActor in
            defer { operation = nil }
            do {
                switch action {
                case .test:
                    try await service.testConnection()
                    result = "连接成功，当前模型已返回文字。"
                case .refresh:
                    let count = try await service.refreshModels()
                    result = count == 0 ? "供应商没有返回可用的模型 ID，已保留手填模型。" : "已获取 \(count) 个模型。"
                }
            } catch is CancellationError {
                result = nil
            } catch {
                result = AIError.message(for: error)
            }
        }
    }
}

@MainActor
private struct AIProviderEditor: View {
    @Environment(\.dismiss) private var dismiss
    let service: AIService
    let existing: Bool
    let originalOrigin: String?
    let originallyHadKey: Bool
    @State private var draft: AIProvider
    @State private var modelsText: String
    @State private var keyText = ""
    @State private var removeKey = false
    @State private var confirmingDelete = false
    @State private var errorMessage: String?

    init(service: AIService, provider: AIProvider, existing: Bool) {
        self.service = service
        self.existing = existing
        self.originalOrigin = try? AIEndpoint(baseURL: provider.baseURL).origin
        self.originallyHadKey = existing && service.hasStoredKey(for: provider)
        _draft = State(initialValue: provider)
        _modelsText = State(initialValue: provider.models.joined(separator: "\n"))
    }

    private var origin: String? { try? AIEndpoint(baseURL: draft.baseURL).origin }
    private var draftModels: [String] { AIProvider.uniqueModels(modelsText.components(separatedBy: .newlines)) }
    private var modelChoices: [String] { AIProvider.uniqueModels(draftModels + draft.discoveredModels + [draft.defaultModel]) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("取消", role: .cancel) { dismiss() }
                Spacer()
                Button("保存", action: save).fontWeight(.semibold)
            }
            .padding()
            Divider()
            Form {
                Section {
                    TextField("供应商名称", text: $draft.name)
                    Picker("接口协议", selection: $draft.api) {
                        ForEach(AIAPI.allCases) { api in Text(api.label).tag(api) }
                    }
                    .pickerStyle(.menu)
                    TextField("基础地址", text: $draft.baseURL, prompt: Text("https://example.com"))
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("生成接口路径（可选）", text: $draft.generationPath, prompt: Text(draft.api.defaultRoute))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("模型列表路径（可选）", text: $draft.modelsPath, prompt: Text("models"))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text(existing ? "编辑供应商" : "添加供应商")
                } footer: {
                    Text("仅使用 HTTPS，不自动添加 /v1。要使用 /v1，可在基础地址末尾填写；以 / 开头的接口路径从同一主机根目录开始，否则追加到基础地址之后。")
                }

                Section {
                    Picker("鉴权方式", selection: $draft.authentication) {
                        ForEach(AIAuthentication.allCases) { auth in Text(auth.label).tag(auth) }
                    }
                    .pickerStyle(.menu)
                    if draft.authentication != .none {
                        if let origin {
                            Text("密钥仅发送给 \(origin)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            SecureField(originallyHadKey && origin == originalOrigin && !removeKey ? "输入新密钥以替换" : "输入密钥",
                                        text: $keyText)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        } else {
                            Text("请先填写有效的 HTTPS 基础地址。")
                                .foregroundStyle(.secondary)
                        }
                        if originallyHadKey && origin == originalOrigin {
                            if removeKey {
                                Button("撤销移除密钥") { removeKey = false }
                            } else {
                                Button("移除已保存的密钥", role: .destructive) {
                                    keyText = ""
                                    removeKey = true
                                }
                            }
                        }
                    }
                } header: {
                    Text("鉴权")
                } footer: {
                    Text("密钥仅保存在本机钥匙串。修改主机或端口、或改为不鉴权，保存时会移除原密钥。不会跟随重定向。")
                }

                Section {
                    Picker("从列表选择默认模型", selection: Binding(get: { draft.defaultModel.aiTrimmed }, set: {
                        draft.defaultModel = $0
                    })) {
                        Text("未设置").tag("")
                        ForEach(modelChoices, id: \.self) { model in Text(model).tag(model) }
                    }
                    .pickerStyle(.menu)
                    TextField("手填默认模型 ID", text: $draft.defaultModel)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    VStack(alignment: .leading, spacing: 0) {
                        Text("手填模型列表（每行一个 ID）").font(.subheadline)
                        TextEditor(text: $modelsText)
                            .frame(minHeight: 64)
                            .accessibilityLabel("手填模型列表，每行一个 ID")
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    Picker("思考强度", selection: $draft.reasoning) {
                        ForEach(AIReasoning.allCases) { reasoning in Text(reasoning.label).tag(reasoning) }
                    }
                    .pickerStyle(.menu)
                } header: {
                    Text("模型")
                } footer: {
                    Text("要获取在线模型列表，请保存并将此供应商选为当前供应商，再点「刷新模型列表」。若模型不支持指定的思考强度，请选「供应商默认」。")
                }

                if existing {
                    Section {
                        Button("删除供应商", role: .destructive) { confirmingDelete = true }
                    }
                }
            }
        }
        .onChange(of: origin) { _, _ in
            keyText = ""
            removeKey = false
        }
        .onChange(of: draft.authentication) { _, _ in
            keyText = ""
            removeKey = false
        }
        .confirmationDialog("删除此供应商及其密钥？", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("删除供应商", role: .destructive, action: delete)
        }
        .alert("未能保存更改", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func save() {
        var provider = draft
        provider.models = draftModels
        let keyChange: AIKeyChange
        if !keyText.aiTrimmed.isEmpty { keyChange = .replace(keyText) }
        else { keyChange = removeKey ? .remove : .keep }
        do {
            try service.saveProvider(provider, keyChange: keyChange)
            keyText = ""
            dismiss()
        } catch { errorMessage = AIError.message(for: error) }
    }

    private func delete() {
        do {
            try service.deleteProvider(draft.id)
            keyText = ""
            dismiss()
        } catch { errorMessage = AIError.message(for: error) }
    }
}
