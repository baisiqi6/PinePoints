import AppKit
import SwiftUI
import PineCore

@MainActor
final class PanelPinState: ObservableObject {
    @Published var pinned = false
}

struct PopoverView: View {
    @ObservedObject var preferences: Preferences
    @ObservedObject var pinState: PanelPinState
    let onChange: () -> Void
    let onPinChange: (Bool) -> Void
    let onTextHover: (Bool) -> Void
    let onPreview: () -> Void
    let onSelectPack: (String) -> Void
    let onReloadPacks: () -> Void
    let onOpenPacksFolder: () -> Void
    let onQuit: () -> Void

    private let columns = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            quickSettings
            Divider()
            spritePacks
            styleSection("文字输入态", options: Self.textCards, selected: $preferences.textInputStyle,
                         alternative: .none, alternativeTitle: "仅原生")
            styleSection("晃动定位", options: Self.shakeCards, selected: $preferences.shakeLocateStyle,
                         alternative: .off, alternativeTitle: "关闭")
            Divider()
            demo
            footer
        }
        .padding(15)
        .frame(width: 336)
        .fixedSize(horizontal: true, vertical: true)
    }

    private var header: some View {
        HStack(spacing: 9) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 36, height: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("PinePoints").font(.system(size: 16, weight: .semibold))
                Text(preferences.status)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                pinState.pinned.toggle()
                onPinChange(pinState.pinned)
            } label: {
                Image(systemName: pinState.pinned ? "pin.fill" : "pin")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(pinState.pinned ? Color.accentColor : Color.secondary)
                    .frame(width: 22, height: 22)
                    .background(pinState.pinned ? Color.accentColor.opacity(0.14) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .help(pinState.pinned ? "取消固定面板" : "固定面板不自动收起")
            .accessibilityLabel(pinState.pinned ? "取消固定面板" : "固定面板")
            Toggle("启用 PinePoints", isOn: setting($preferences.enabled))
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
        }
    }

    private var quickSettings: some View {
        VStack(spacing: 7) {
            HStack(spacing: 3) {
                Toggle("隐藏系统指针", isOn: setting($preferences.hidesCursor))
                Spacer(minLength: 2)
                Toggle("雪花拖尾", isOn: setting($preferences.trail))
                Spacer(minLength: 2)
                Toggle("Dock 积雪", isOn: setting($preferences.snow))
            }
            .toggleStyle(.checkbox)
            .controlSize(.mini)
            .font(.system(size: 11))
            segmented("画面风格", selection: setting($preferences.visualStyle), choices: VisualStyle.allCases, title: \.title)
            segmented("指针大小", selection: setting($preferences.size), choices: PointerSize.allCases, title: \.title)
            segmented("灯光外观", selection: setting($preferences.appearance),
                      choices: AppearanceMode.allCases, title: \.title)
        }
    }

    private func segmented<Value: Hashable>(_ label: String, selection: Binding<Value>,
                                             choices: [Value], title: KeyPath<Value, String>) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Picker(label, selection: selection) {
                ForEach(choices, id: \.self) { option in Text(option[keyPath: title]).tag(option) }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.small)
        }
    }

    private var spritePacks: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text("精灵角色").font(.system(size: 12, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                packAction("打开本地精灵目录", icon: "folder", action: onOpenPacksFolder)
                packAction("刷新本地精灵列表", icon: "arrow.clockwise", action: onReloadPacks)
            }
            if preferences.availablePacks.count > 4 {
                ScrollView { packGrid }
                    .frame(height: 132)
            } else {
                packGrid
            }
        }
    }

    private func packAction(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .help(title)
    }

    private var packGrid: some View {
        LazyVGrid(columns: columns, spacing: 5) {
            ForEach(preferences.availablePacks) { pack in
                let active = pack.id == preferences.selectedPackID
                let isPixelThumb = (pack.manifest?.style ?? preferences.visualStyle) == .pixel
                Button {
                    onSelectPack(pack.id)
                } label: {
                    HStack(spacing: 7) {
                        if let image = pack.previewImage {
                            Image(nsImage: image)
                                .resizable()
                                .interpolation(isPixelThumb ? .none : .high)
                                .scaledToFit()
                                .frame(width: 22, height: 22)
                                .accessibilityHidden(true)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pack.name).font(.system(size: 11, weight: .semibold))
                            Text(pack.author).font(.system(size: 9)).foregroundStyle(.secondary)
                        }
                        .lineLimit(1)
                        Spacer(minLength: 0)
                        if active {
                            Image(systemName: "checkmark")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(.horizontal, 7)
                    .frame(height: 40)
                    .background(active ? Color.accentColor.opacity(0.13) : Color.primary.opacity(0.045),
                                in: RoundedRectangle(cornerRadius: 7))
                    .overlay {
                        if active {
                            RoundedRectangle(cornerRadius: 7)
                                .strokeBorder(Color.accentColor.opacity(0.34), lineWidth: 1)
                                .allowsHitTesting(false)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .help(pack.summary.isEmpty ? pack.name : pack.summary)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }

    private func styleSection<Value: Hashable>(_ title: String, options: [StyleCard<Value>],
                                                selected: Binding<Value>, alternative: Value,
                                                alternativeTitle: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.system(size: 12, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                let active = selected.wrappedValue == alternative
                Button {
                    setting(selected).wrappedValue = alternative
                } label: {
                    Text(alternativeTitle)
                        .font(.system(size: 10, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? Color.accentColor : Color.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(active ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.06), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
            LazyVGrid(columns: columns, spacing: 5) {
                ForEach(options, id: \.value) { card in
                    let active = selected.wrappedValue == card.value
                    Button {
                        setting(selected).wrappedValue = card.value
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: card.symbol)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(active ? Color.accentColor : Color.secondary)
                                .frame(width: 18)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(card.title)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.primary)
                                Text(card.detail)
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                            }
                            .lineLimit(1)
                            Spacer(minLength: 0)
                            if active {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 8, weight: .semibold))
                                    .foregroundStyle(Color.accentColor)
                                    .accessibilityHidden(true)
                            }
                        }
                        .padding(.horizontal, 7)
                        .frame(height: 38)
                        .background(active ? Color.accentColor.opacity(0.13) : Color.primary.opacity(0.045),
                                    in: RoundedRectangle(cornerRadius: 7))
                        .overlay {
                            if active {
                                RoundedRectangle(cornerRadius: 7)
                                    .strokeBorder(Color.accentColor.opacity(0.34), lineWidth: 1)
                                    .allowsHitTesting(false)
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(card.title)
                    .accessibilityHint(card.detail)
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
        }
    }

    private var demo: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("即时体验").font(.system(size: 12, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 6) {
                TextField("移到这里试试文字态…", text: $preferences.demoText)
                    .textFieldStyle(.roundedBorder)
                    .onHover(perform: onTextHover)
                    .accessibilityLabel("体验文字输入态")
                Button("试一下晃动", action: onPreview)
                    .buttonStyle(.bordered)
                    .disabled(!preferences.enabled || preferences.shakeLocateStyle == .off)
                    .fixedSize()
            }
            .controlSize(.small)
        }
    }

    private var footer: some View {
        HStack {
            Text("v0.5.0 · ⌃⌥P 唤出").monospacedDigit().foregroundStyle(.secondary)
            Spacer()
            Button("退出并恢复指针 (⌘Q)", action: onQuit)
                .buttonStyle(.plain)
                .keyboardShortcut("q", modifiers: .command)
        }
        .font(.system(size: 10))
    }

    private func setting<Value>(_ binding: Binding<Value>) -> Binding<Value> {
        Binding(get: { binding.wrappedValue }, set: { value in
            binding.wrappedValue = value
            onChange()
        })
    }

    private struct StyleCard<Value> {
        let value: Value
        let title: String
        let detail: String
        let symbol: String
    }

    private static let textCards: [StyleCard<TextInputStyle>] = [
        .init(value: .candle, title: "秉烛", detail: "细烛指针 · 暖焰", symbol: "flame"),
        .init(value: .starPin, title: "摘星挂坠", detail: "星光细针 · 亮星", symbol: "star"),
        .init(value: .snowCap, title: "笔尖积雪", detail: "冰晶细针 · 雪帽", symbol: "snowflake"),
        .init(value: .miniCompanion, title: "小树跟班", detail: "松绿细针 · 小树", symbol: "tree"),
    ]

    private static let shakeCards: [StyleCard<ShakeLocateStyle>] = [
        .init(value: .snowGlobe, title: "摇晃水晶球", detail: "雪在球中转", symbol: "globe"),
        .init(value: .polarisBeacon, title: "北极星信标", detail: "星芒指路", symbol: "sparkle"),
        .init(value: .snowVortex, title: "万雪归心", detail: "卷雪成旋", symbol: "hurricane"),
        .init(value: .midnightSpotlight, title: "雪夜聚光灯", detail: "暗中微光", symbol: "flashlight.on.fill"),
    ]
}
