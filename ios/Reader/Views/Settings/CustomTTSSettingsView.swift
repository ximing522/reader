import SwiftUI
import AVFoundation
import UIKit

/// 听书语音与自定义 HTTP TTS 配置页（支持系统语音语速/音调、睡眠定时 + Legado 兼容 HTTP TTS 接口试听与剪贴板导入）
struct CustomTTSSettingsView: View {
    @State private var settings = AppSettings.shared
    @State private var tts = TTSService.shared
    @State private var isTesting: Bool = false
    @State private var testStatus: String? = nil

    private let quickSpeeds: [(label: String, rate: Float)] = [
        ("0.8x", 0.40),
        ("1.0x", 0.50),
        ("1.25x", 0.625),
        ("1.5x", 0.75),
        ("2.0x", 1.00)
    ]

    var body: some View {
        Form {
            Section("语音引擎选择") {
                Toggle("启用自定义 HTTP TTS 接口", isOn: $settings.customTTSEnabled)
            }

            Section("语速、音调与定时关闭") {
                HStack {
                    Text("朗读倍速")
                    Slider(value: $settings.ttsRate, in: 0.35...1.0, step: 0.025)
                    Text(String(format: "%.2fx", settings.ttsRate * 2))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 46, alignment: .trailing)
                }

                HStack(spacing: 8) {
                    ForEach(quickSpeeds, id: \.label) { item in
                        let selected = abs(settings.ttsRate - item.rate) < 0.02
                        Button(item.label) {
                            settings.ttsRate = item.rate
                        }
                        .font(.caption.weight(selected ? .bold : .medium).monospacedDigit())
                        .foregroundStyle(selected ? .white : .primary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(selected ? Color.accentColor : Color(.tertiarySystemFill), in: Capsule())
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)

                HStack {
                    Text("语音音调")
                    Slider(value: $settings.ttsPitch, in: 0.6...1.5, step: 0.05)
                    Text(String(format: "%.2f", settings.ttsPitch))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 46, alignment: .trailing)
                }

                HStack {
                    Text("定时关闭")
                    Spacer()
                    if let label = tts.sleepTimerLabel {
                        Text("剩余 \(label)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Color.accentColor)
                    }
                    Menu(tts.sleepTimerLabel == nil ? "未开启" : "更改") {
                        Button("关闭定时") { tts.setSleepTimer(minutes: 0) }
                        Button("15 分钟后关闭") { tts.setSleepTimer(minutes: 15) }
                        Button("30 分钟后关闭") { tts.setSleepTimer(minutes: 30) }
                        Button("45 分钟后关闭") { tts.setSleepTimer(minutes: 45) }
                        Button("60 分钟后关闭") { tts.setSleepTimer(minutes: 60) }
                    }
                }
            }

            if !settings.customTTSEnabled {
                Section("系统原生中文人声") {
                    Picker("中文发音人", selection: $settings.ttsVoiceIdentifier) {
                        Text("系统默认中文").tag("")
                        ForEach(TTSService.shared.availableChineseVoices, id: \.identifier) { voice in
                            Text("\(voice.name) (\(voice.language))").tag(voice.identifier)
                        }
                    }
                }
            } else {
                Section {
                    TextField("接口名称（如：Edge-TTS / 自建语音）", text: $settings.customTTSName)
                    Picker("请求方式", selection: $settings.customTTSMethod) {
                        Text("GET").tag("GET")
                        Text("POST").tag("POST")
                    }
                    .pickerStyle(.segmented)

                    TextField("接口 URL 模板（支持 {{speakText}} / {{speakSpeed}}）", text: $settings.customTTSUrlTemplate, axis: .vertical)
                        .lineLimit(2...4)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.footnote.monospaced())

                    TextField("请求头 JSON（可选，如 {\"Authorization\":\"Bearer ...\"}）", text: $settings.customTTSHeaders, axis: .vertical)
                        .lineLimit(2...4)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.footnote.monospaced())

                    if settings.customTTSMethod == "POST" {
                        TextField("POST Body 模板（如 {\"text\":\"{{speakText}}\",\"speed\":{{speakSpeed}}}）", text: $settings.customTTSBodyTemplate, axis: .vertical)
                            .lineLimit(2...5)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.footnote.monospaced())
                    }

                    Button {
                        if let raw = UIPasteboard.general.string,
                           let importedName = TTSService.importLegadoHttpTTS(from: raw) {
                            testStatus = "已从剪贴板导入 Legado 语音规则「\(importedName)」"
                        } else {
                            testStatus = "剪贴板未识别到有效的 Legado HttpTTS JSON"
                        }
                    } label: {
                        Label("从剪贴板导入 Legado HttpTTS JSON", systemImage: "doc.on.clipboard")
                    }

                    Button {
                        runTest()
                    } label: {
                        HStack {
                            if isTesting {
                                ProgressView().scaleEffect(0.8)
                            }
                            Text(isTesting ? "正在请求语音流试听…" : "试听当前自定义 TTS 接口")
                        }
                    }
                    .disabled(isTesting || settings.customTTSUrlTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if let testStatus {
                        Text(testStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("自定义 HTTP TTS 接口配置")
                } footer: {
                    Text("兼容安卓开源阅读 Legado HttpTTS 变量模板（{{speakText}}、{{java.encodeURI(speakText)}}、{{speakSpeed}}）。返回 MP3/WAV/AAC 音频流即可后台锁屏播放；若接口超时会自动回退系统语音，不中断听书。")
                }
            }
        }
        .appleBooksListSurface()
        .navigationTitle("听书与自定义 TTS")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func runTest() {
        isTesting = true
        testStatus = nil
        Task {
            defer { isTesting = false }
            do {
                let data = try await TTSService.shared.testCustomTTS()
                testStatus = "试听成功：收到 \(data.count / 1024) KB 音频流并已开始播放"
            } catch {
                testStatus = "试听失败：\(error.localizedDescription)"
            }
        }
    }
}
