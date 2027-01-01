import SwiftUI
import UniformTypeIdentifiers

struct FontManageView: View {
    private let fontService = CustomFontService.shared
    private let readingSettings = ReadingSettings.shared
    
    @State private var showFileImporter = false
    @State private var importError: String?
    @State private var showImportError = false
    @State private var statusMessage: String?
    @State private var showStatusMessage = false
    @State private var fontToDelete: CustomFontService.FontInfo?
    @State private var deleteUsages: [String] = []
    @State private var showDeleteConfirm = false
    @State private var refreshToken = 0
    
    var body: some View {
        List {
            Section("默认字体") {
                Button {
                    readingSettings.fontFamily = "System"
                    refreshToken += 1
                    statusMessage = "已切换为系统默认字体"
                    showStatusMessage = true
                } label: {
                    HStack {
                        Text("系统默认字体")
                            .font(.themed(.body).weight(.medium))
                            .appThemeText(.primary)
                        Spacer()
                        if readingSettings.fontFamily == "System" {
                            Image(systemName: "checkmark")
                                .foregroundColor(.accentColor)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .glassListSection()

            if fontService.importedFonts.isEmpty {
                Section {
                    ContentUnavailableView {
                        AppThemeSettingsLabel("暂无自定义字体", systemImage: "textformat", titleLevel: .secondary)
                    } description: {
                        Text("点击右上角导入，或将 .ttf/.otf/.ttc 放入「文件 → 我的 iPhone → Leaflow」后点击扫描。")
                    }
                    Button {
                        scanLocalFonts()
                    } label: {
                        Label("扫描「文件」App 中的字体", systemImage: "folder.badge.plus")
                    }
                }
                .glassListSection()
            } else {
                Section {
                    ForEach(fontService.importedFonts) { font in
                        fontRow(font)
                    }
                    .onDelete { indexSet in
                        guard let index = indexSet.first else { return }
                        confirmDelete(fontService.importedFonts[index])
                    }
                    Button {
                        scanLocalFonts()
                    } label: {
                        Label("扫描「文件」App 中的字体", systemImage: "folder.badge.plus")
                    }
                } header: {
                    Text("\(fontService.importedFonts.count) 个自定义字体（点击切换为阅读字体）")
                }
                .glassListMultiRowSection()
            }
        }
        .glassSettingsListStyle()
        .id(refreshToken)
        .navigationTitle("字体管理")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showFileImporter = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: CustomFontService.supportedImportContentTypes,
            allowsMultipleSelection: true
        ) { result in
            handleImport(result)
        }
        .alert("提示", isPresented: $showStatusMessage) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(statusMessage ?? "")
        }
        .alert("导入失败", isPresented: $showImportError) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
        .alert("确认删除字体", isPresented: $showDeleteConfirm) {
            Button("取消", role: .cancel) {
                fontToDelete = nil
            }
            Button("删除", role: .destructive) {
                if let font = fontToDelete {
                    fontService.deleteFont(font)
                    fontToDelete = nil
                    refreshToken += 1
                }
            }
        } message: {
            if let font = fontToDelete {
                if deleteUsages.isEmpty {
                    Text("确定要删除字体「\(font.managementDisplayName)」吗？")
                } else {
                    Text("字体「\(font.managementDisplayName)」正在被以下位置使用：\(deleteUsages.joined(separator: "、"))。\n删除后将自动回退为系统字体。")
                }
            }
        }
    }
    
    @ViewBuilder
    private func fontRow(_ font: CustomFontService.FontInfo) -> some View {
        let isSelected = readingSettings.fontFamily == font.postScriptName
        Button {
            readingSettings.fontFamily = font.postScriptName
            refreshToken += 1
            statusMessage = "已将阅读字体切换为「\(font.managementDisplayName)」"
            showStatusMessage = true
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(font.managementDisplayName)
                            .font(.themed(.body).weight(.semibold))
                            .appThemeText(.primary)
                            .lineLimit(1)

                        Text(fontDetailText(font))
                            .font(.themed(.caption))
                            .appThemeText(.secondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    if isSelected {
                        Image(systemName: "checkmark")
                            .foregroundColor(.accentColor)
                    } else {
                        let usages = fontService.fontUsageDescriptions(font.postScriptName)
                        if !usages.isEmpty {
                            Text(usages.joined(separator: " · "))
                                .font(.themed(.caption))
                                .appThemeText(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                
                Text("落霞与孤鹜齐飞 秋水共长天一色 ABCDabcd1234")
                    .font(.custom(font.postScriptName, size: 15))
                    .appThemeText(.secondary)
                    .lineLimit(1)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                confirmDelete(font)
            } label: {
                Label("删除", systemImage: "trash")
            }
        }
    }

    private func scanLocalFonts() {
        let result = fontService.scanDocumentsForFonts()
        if result.imported > 0 {
            if let last = result.lastFont {
                readingSettings.fontFamily = last.postScriptName
            }
            statusMessage = "已导入 \(result.imported) 个字体文件"
        } else {
            statusMessage = "未在「文件 → 我的 iPhone → Leaflow」中找到新字体文件（支持 .ttf / .otf / .ttc）。"
        }
        refreshToken += 1
        showStatusMessage = true
    }

    private func fontDetailText(_ font: CustomFontService.FontInfo) -> String {
        if font.hasOriginalFileName {
            return "\(font.internalDisplayName) · \(font.postScriptName)"
        }
        return "旧版未记录原文件名 · 存储文件 \(font.fileName)"
    }
    
    private func confirmDelete(_ font: CustomFontService.FontInfo) {
        fontToDelete = font
        deleteUsages = fontService.fontUsageDescriptions(font.postScriptName)
        showDeleteConfirm = true
    }
    
    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            var errors: [String] = []
            for url in urls {
                let importResult = fontService.importFont(from: url)
                if case .failure(let error) = importResult {
                    errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            if !errors.isEmpty {
                let message = errors.joined(separator: "\n")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    importError = message
                    showImportError = true
                }
            }
            refreshToken += 1
            
        case .failure(let error):
            let message = error.localizedDescription
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                importError = message
                showImportError = true
            }
        }
    }
}
