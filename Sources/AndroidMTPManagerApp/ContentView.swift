import SwiftUI
import UniformTypeIdentifiers
import AVKit
import AppKit

struct ContentView: View {
    @EnvironmentObject var model: MTPViewModel
    @ObservedObject private var i18n = LocalizationCenter.shared
    @State private var isDropTargeted = false
    @FocusState private var renamingFieldID: UInt32?
    @FocusState private var listFocused: Bool
    @State private var hoveredSortKey: FileSortKey?
    @State private var windowWidth: CGFloat = 1200
    private let typeColumnWidth: CGFloat = 90
    private let dateColumnWidth: CGFloat = 190
    private let sizeColumnWidth: CGFloat = 120
    private let contextMenuTitleWidth: CGFloat = 132
    private let contextMenuShortcutWidth: CGFloat = 46

    private func t(_ zh: String, _ en: String) -> String {
        i18n.text(zh, en)
    }

    private func menuItemLabel(_ title: String, icon: String, shortcut: String? = nil) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .frame(width: 14)
            Text(title)
                .frame(width: contextMenuTitleWidth, alignment: .leading)
            if let shortcut {
                Text(shortcut)
                    .foregroundStyle(.secondary)
                    .frame(width: contextMenuShortcutWidth, alignment: .trailing)
            } else {
                Text(" ")
                    .frame(width: contextMenuShortcutWidth, alignment: .trailing)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
        }
        .frame(minWidth: 208, alignment: .leading)
    }

    @ViewBuilder
    private func toolbarLabel(_ title: String, systemImage: String) -> some View {
        if compactToolbarMode {
            Image(systemName: systemImage)
        } else {
            Label(title, systemImage: systemImage)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    private var compactToolbarMode: Bool {
        windowWidth < 1180
    }

    var body: some View {
        Group {
            if model.showConnectDeviceOnly {
                connectDeviceView
            } else if model.isTerminating {
                terminatingView
            } else if model.isMTPBusyBlocked {
                mtpBusyView
            } else if model.isCopying {
                copyingView
            } else if model.isUploading {
                uploadingView
            } else if model.isDownloading {
                downloadingView
            } else {
                HSplitView {
                    sidebar
                        .frame(minWidth: 220, idealWidth: 250, maxWidth: 320)
                    VStack(spacing: 0) {
                        toolbar
                        Divider()
                        breadcrumbBar
                        Divider()
                        if showPreviewPane {
                            HSplitView {
                                VStack(spacing: 0) {
                                    listHeader
                                    fileList
                                }
                                previewPane
                                    .frame(minWidth: 260, idealWidth: 320, maxWidth: 420)
                            }
                        } else {
                            VStack(spacing: 0) {
                                listHeader
                                fileList
                            }
                        }
                        Divider()
                        transferProgressBar
                        Divider()
                        listStatusBar
                    }
                    .overlay(alignment: .topLeading) {
                        keyboardShortcutLayer
                    }
                    .onDrop(of: [UTType.fileURL.identifier], isTargeted: $isDropTargeted, perform: handleFileDrop(providers:))
                    .overlay {
                        if isDropTargeted {
                            RoundedRectangle(cornerRadius: 10)
                                .strokeBorder(.blue, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                                .background(Color.blue.opacity(0.08))
                                .padding(12)
                                .overlay {
                                    Text(t("拖拽文件到这里，上传到当前目录", "Drop files here to upload to current folder"))
                                        .font(.headline)
                                        .foregroundStyle(.blue)
                                }
                        }
                    }
                    .overlay {
                        if model.isBusy {
                            ProgressView(t("处理中...", "Processing..."))
                                .padding(12)
                                .background(.thinMaterial)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
            }
        }
        .onChange(of: i18n.language) { _ in
            model.refreshLocalizedTexts()
        }
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { windowWidth = proxy.size.width }
                    .onChange(of: proxy.size.width) { width in
                        windowWidth = width
                    }
            }
        )
    }

    private var connectDeviceView: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "externaldrive.badge.questionmark")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text(t("请连接设备", "Please connect device"))
                .font(.title2.weight(.semibold))
            Text(model.connectOnlyMessage)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 560)
            Button(t("刷新连接", "Refresh")) {
                model.refreshDevices()
            }
            .buttonStyle(.borderedProminent)
            Spacer()
        }
        .padding(24)
    }

    private var mtpBusyView: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "externaldrive.badge.exclamationmark")
                .font(.system(size: 38))
                .foregroundStyle(.orange)
            Text(t("MTP 正在被其他应用占用", "MTP is busy in another app"))
                .font(.title3.weight(.semibold))
            Text(model.mtpBusyMessage.isEmpty ? t("请关闭其他 MTP 应用后，点击刷新连接。", "Please close other MTP apps and click Refresh.") : model.mtpBusyMessage)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 560)
            Button(t("刷新连接", "Refresh")) {
                model.retryMTPConnection()
            }
            .buttonStyle(.borderedProminent)
            Spacer()
        }
        .padding(24)
    }

    private var terminatingView: some View {
        VStack(spacing: 14) {
            Spacer()
            ProgressView()
                .controlSize(.large)
            Text(t("应用正在退出", "App is quitting"))
                .font(.title3.weight(.semibold))
            Text(t("正在关闭 MTP 连接，请稍候...", "Closing MTP session, please wait..."))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(24)
    }

    private var uploadingView: some View {
        VStack(spacing: 18) {
            Spacer()
            Text(t("正在上传文件", "Uploading"))
                .font(.title2.weight(.semibold))
            ProgressView(value: model.uploadProgress, total: 1.0)
                .progressViewStyle(.linear)
                .frame(maxWidth: 520)
            Text(progressDetailText)
                .font(.body.monospacedDigit())
                .foregroundStyle(.secondary)
            Text(model.uploadProgressText.isEmpty ? t("请稍候...", "Please wait...") : model.uploadProgressText)
                .font(.caption)
                .foregroundStyle(.secondary)
            Button(model.isUploadCancelling ? t("取消中...", "Canceling...") : t("取消上传", "Cancel upload")) {
                model.cancelUpload()
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.isUploadCancelling)
            Spacer()
        }
        .padding(24)
    }

    private var progressDetailText: String {
        let sent = ByteCountFormatter.string(fromByteCount: Int64(model.uploadBytesSent), countStyle: .file)
        let total = ByteCountFormatter.string(fromByteCount: Int64(model.uploadBytesTotal), countStyle: .file)
        return "\(sent) / \(total)"
    }

    private var downloadProgressDetailText: String {
        let sent = ByteCountFormatter.string(fromByteCount: Int64(model.downloadBytesSent), countStyle: .file)
        let total = ByteCountFormatter.string(fromByteCount: Int64(model.downloadBytesTotal), countStyle: .file)
        return "\(sent) / \(total)"
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            List {
                Section(t("设备", "Devices")) {
                    ForEach(model.devices) { device in
                        HStack(spacing: 8) {
                            Button {
                                model.selectedDevice = device
                                model.selectedStorage = device.storages.first
                                model.selectionChanged()
                            } label: {
                                HStack {
                                    Image(systemName: "iphone")
                                    Text(device.displayName)
                                    Spacer()
                                    if model.selectedDevice == device {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                            .buttonStyle(.plain)

                            Button {
                                model.ejectDevice(device)
                            } label: {
                                Image(systemName: "eject.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help(t("弹出设备", "Eject device"))
                        }
                    }
                }

                if let device = model.selectedDevice {
                    Section(t("存储", "Storage")) {
                        ForEach(Array(device.storages.enumerated()), id: \.element.id) { index, storage in
                            Button {
                                model.selectedStorage = storage
                                model.selectionChanged()
                            } label: {
                                HStack {
                                    Image(systemName: "internaldrive")
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\(t("存储", "Storage")) \(index + 1)")
                                        Text(storage.description)
                                            .lineLimit(1)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if model.selectedStorage == storage {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .overlay(alignment: .bottomLeading) {
                if let error = model.errorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .padding(10)
                }
            }
            Divider()
            sidebarDeviceStatusBar
        }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                Button { model.goUp() } label: { toolbarLabel(t("返回", "Back"), systemImage: "chevron.left") }
                    .keyboardShortcut(.upArrow, modifiers: [.command])
                    .disabled(!model.canGoUp)
                    .help(t("返回", "Back"))
                Button { model.refreshCurrentDirectory() } label: { toolbarLabel(t("刷新", "Refresh"), systemImage: "arrow.clockwise") }
                    .help(t("刷新", "Refresh"))
            }
            .padding(3)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.secondary.opacity(0.10))
            )

            HStack(spacing: 2) {
                Button { model.openOrDownloadSelected() } label: { toolbarLabel(t("打开", "Open"), systemImage: "folder") }
                    .disabled(model.selectedEntry == nil)
                    .keyboardShortcut(.downArrow, modifiers: [.command])
                    .help(t("打开", "Open"))
                Button { model.uploadFile() } label: { toolbarLabel(t("上传", "Upload"), systemImage: "square.and.arrow.up") }
                    .help(t("上传", "Upload"))
                Button { model.downloadSelected() } label: { toolbarLabel(t("下载", "Download"), systemImage: "square.and.arrow.down") }
                    .disabled(model.selectedEntry == nil || (model.selectedEntry.map { !model.canDownload($0) } ?? true))
                    .help(t("下载", "Download"))
                Button { model.toggleHiddenFiles() } label: { toolbarLabel(model.hiddenFilesToggleToolbarTitle, systemImage: model.hiddenFilesToggleIcon) }
                    .help(model.hiddenFilesToggleTitle)
            }
            .padding(3)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.secondary.opacity(0.10))
            )

            HStack(spacing: 2) {
                Button { model.startRenameSelected() } label: { toolbarLabel(t("重命名", "Rename"), systemImage: "pencil") }
                    .disabled(model.selectedEntry == nil)
                    .keyboardShortcut(.return, modifiers: [])
                    .help(t("重命名", "Rename"))
                Button(role: .destructive) { model.deleteSelected() } label: { toolbarLabel(t("删除", "Delete"), systemImage: "trash") }
                    .disabled(model.selectedEntry == nil)
                    .help(t("删除", "Delete"))
            }
            .padding(3)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.secondary.opacity(0.10))
            )

            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Slider(value: rowDensitySliderValue, in: 0...3, step: 1)
                    .frame(width: 150)
                Image(systemName: "line.3.horizontal")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            Spacer()
            languageSwitcher
        }
        .buttonStyle(FinderToolbarButtonStyle())
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }

    private var rowDensitySliderValue: Binding<Double> {
        Binding<Double>(
            get: {
                switch model.rowDensity {
                case .compact: return 0
                case .normal: return 1
                case .large: return 2
                case .xlarge: return 3
                }
            },
            set: { value in
                switch Int(value.rounded()) {
                case 0: model.rowDensity = .compact
                case 1: model.rowDensity = .normal
                case 2: model.rowDensity = .large
                default: model.rowDensity = .xlarge
                }
            }
        )
    }

    private var languageSwitcher: some View {
        HStack(spacing: 8) {
            Button {
                i18n.setLanguage(.zh)
            } label: {
                HStack(spacing: 4) {
                    Text("🇨🇳")
                    if !compactToolbarMode {
                        Text("中文")
                            .font(.caption)
                    }
                }
                    .frame(height: 28)
                    .padding(.horizontal, 6)
                    .background((i18n.language == .zh ? Color.accentColor.opacity(0.14) : Color.gray.opacity(0.12)))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .saturation(i18n.language == .zh ? 1 : 0)
                    .opacity(i18n.language == .zh ? 1 : 0.75)
            }
            .buttonStyle(.plain)
            .help("中文")

            Button {
                i18n.setLanguage(.en)
            } label: {
                HStack(spacing: 4) {
                    Text("🇺🇸")
                    if !compactToolbarMode {
                        Text("EN")
                            .font(.caption)
                    }
                }
                    .frame(height: 28)
                    .padding(.horizontal, 6)
                    .background((i18n.language == .en ? Color.accentColor.opacity(0.14) : Color.gray.opacity(0.12)))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .saturation(i18n.language == .en ? 1 : 0)
                    .opacity(i18n.language == .en ? 1 : 0.75)
            }
            .buttonStyle(.plain)
            .help("English")
        }
    }

    private var breadcrumbBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(model.breadcrumbs.enumerated()), id: \.element.id) { index, crumb in
                    if index > 0 {
                        Image(systemName: "chevron.right")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                    }
                    Button(crumb.name) {
                        model.openBreadcrumb(at: index)
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var listHeader: some View {
        HStack {
            sortHeader(t("名称", "Name"), key: .name, width: nil, alignment: .leading)
            Spacer()
            sortHeader(t("类型", "Type"), key: .type, width: typeColumnWidth, alignment: .leading)
            sortHeader(t("日期", "Date"), key: .date, width: dateColumnWidth, alignment: .trailing)
            sortHeader(t("大小", "Size"), key: .size, width: sizeColumnWidth, alignment: .trailing)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var fileList: some View {
        ScrollViewReader { proxy in
            List(selection: Binding(get: {
                model.selectedEntry?.id
            }, set: { newID in
                if newID == nil, model.renamingEntryID != nil {
                    model.submitRename()
                    return
                }
                model.selectEntry(model.sortedEntries.first(where: { $0.id == newID }))
            })) {
                ForEach(model.sortedEntries) { item in
                    let isEditingRow = model.renamingEntryID == item.id
                    HStack {
                        if isEditingRow {
                            HStack(spacing: 8) {
                                rowIcon(for: item)
                                TextField("", text: $model.renameDraft)
                                    .textFieldStyle(.roundedBorder)
                                    .focused($renamingFieldID, equals: item.id)
                                    .onSubmit { model.submitRename() }
                            }
                        } else {
                            HStack(spacing: 8) {
                                rowIcon(for: item)
                                Text(item.name)
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                        Text(item.typeDisplay)
                            .foregroundStyle(.secondary)
                            .frame(width: typeColumnWidth, alignment: .leading)
                        Text(formatDate(item.modifiedAt))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(width: dateColumnWidth, alignment: .trailing)
                        Text(item.isFolder ? "--" : ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file))
                            .foregroundStyle(.secondary)
                            .frame(width: sizeColumnWidth, alignment: .trailing)
                    }
                    .contentShape(Rectangle())
                    .tag(item.id)
                    .id(item.id)
                    .contextMenu { rowMenu(for: item) }
                    .frame(height: model.rowDensity.rowHeight)
                    .onAppear {
                        if isEditingRow {
                            let id = item.id
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                                renamingFieldID = id
                            }
                        }
                    }
                    .modifier(RowInteractionModifier(
                        isEditingRow: isEditingRow,
                        onDragProvider: { model.dragProvider(for: item) },
                        onTap: {
                            listFocused = true
                            model.handlePrimaryTap(on: item)
                            if model.renamingEntryID != nil, model.renamingEntryID != item.id {
                                model.cancelRename()
                            }
                        }
                    ))
                }
            }
            .onChange(of: model.selectedEntry?.id) { selectedID in
                guard let selectedID else { return }
                DispatchQueue.main.async {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        proxy.scrollTo(selectedID, anchor: .center)
                    }
                }
            }
            .onChange(of: model.showHiddenFiles) { _ in
                guard let firstID = model.sortedEntries.first?.id else { return }
                DispatchQueue.main.async {
                    proxy.scrollTo(firstID, anchor: .top)
                }
            }
        }
        .listStyle(.inset(alternatesRowBackgrounds: true))
        .focusable()
        .focused($listFocused)
        .onAppear { listFocused = true }
        .contextMenu {
            Button { model.createFileDefault() } label: {
                menuItemLabel(t("新建文件", "New File"), icon: "doc.badge.plus")
            }
            Button {
                model.createFolderDefault()
            } label: {
                menuItemLabel(t("新建文件夹", "New Folder"), icon: "folder.badge.plus", shortcut: "⌘N")
            }
            Divider()
            Button {
                model.pasteClipboard()
            } label: {
                menuItemLabel(t("粘贴", "Paste"), icon: "doc.on.clipboard", shortcut: "⌘V")
            }
                .disabled(!model.hasClipboardEntry)
            Divider()
            Button { model.toggleAlbumVisibility() } label: {
                menuItemLabel(model.albumToggleTitle, icon: "photo.on.rectangle")
            }
        }
        .onChange(of: model.renamingEntryID) { newID in
            if newID == nil {
                renamingFieldID = nil
            }
        }
    }

    @ViewBuilder
    private func rowIcon(for item: RemoteEntry) -> some View {
        let imageSize = model.rowDensity.imageIconSize
        let docSize = max(16, imageSize - 4)
        if item.isFolder {
            Image(systemName: "folder.fill")
                .resizable()
                .scaledToFit()
                .frame(width: imageSize, height: imageSize)
                .foregroundStyle(Color.accentColor)
        } else if let thumb = model.thumbnailCache[item.id] {
            Image(nsImage: thumb)
                .resizable()
                .scaledToFit()
                .frame(width: imageSize, height: imageSize)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.secondary.opacity(0.12))
                )
                .clipShape(RoundedRectangle(cornerRadius: 6))
        } else if model.isImageFileName(item.name) || model.isVideoFileName(item.name) || model.isAPKFileName(item.name) {
            Image(systemName: model.isVideoFileName(item.name) ? "film" : (model.isAPKFileName(item.name) ? "app.badge" : "photo"))
                .resizable()
                .scaledToFit()
                .frame(width: imageSize, height: imageSize)
                .foregroundStyle(.secondary)
                .onAppear {
                    if model.canGenerateThumbnail(for: item) {
                        model.requestThumbnailIfNeeded(for: item)
                    }
                }
        } else {
            Image(nsImage: systemFileTypeIcon(for: item))
                .resizable()
                .scaledToFit()
                .frame(width: docSize, height: docSize)
        }
    }

    private func systemFileTypeIcon(for item: RemoteEntry) -> NSImage {
        let ext = URL(fileURLWithPath: item.name).pathExtension.lowercased()
        let contentType = UTType(filenameExtension: ext) ?? .data
        let icon = NSWorkspace.shared.icon(for: contentType)
        icon.size = NSSize(width: model.rowDensity.imageIconSize, height: model.rowDensity.imageIconSize)
        return icon
    }

    private func sortHeader(_ title: String, key: FileSortKey, width: CGFloat?, alignment: Alignment) -> some View {
        Button {
            model.toggleSort(key)
        } label: {
            HStack(spacing: 4) {
                Text(title).font(.caption.weight(.semibold))
                if model.sortKey == key {
                    Image(systemName: model.sortAscending ? "arrow.up" : "arrow.down")
                        .font(.caption2)
                }
            }
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: alignment)
            .frame(width: width, alignment: alignment)
            .contentShape(Rectangle())
            .padding(.horizontal, width == nil ? 6 : 0)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(hoveredSortKey == key ? Color.secondary.opacity(0.12) : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hoveredSortKey = inside ? key : (hoveredSortKey == key ? nil : hoveredSortKey)
        }
    }

    private func formatDate(_ timestamp: UInt64) -> String {
        guard timestamp > 0 else { return "--" }
        let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
        if i18n.language == .zh {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = "yyyy/MM/dd HH:mm"
            return formatter.string(from: date)
        } else {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US")
            formatter.dateFormat = "MM/dd/yy h:mm a"
            return formatter.string(from: date)
        }
    }

    private var previewPane: some View {
        VStack(spacing: 8) {
            Text(t("预览", "Preview"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)
                .padding(.horizontal, 10)

            if let image = model.previewImage {
                GeometryReader { proxy in
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            } else if model.previewVideoURL != nil, let player = model.previewPlayer {
                VideoPreviewPlayerView(player: player)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
            } else if let message = model.previewError {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(12)
            } else {
                Text(t("选择图片文件后可预览", "Select an image file to preview"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(12)
            }

            if let previewName = model.previewName {
                Text(previewName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var listStatusBar: some View {
        VStack(spacing: 6) {
            HStack {
                Text("\(model.visibleEntryCount) \(t("项", "items"))")
                    .foregroundStyle(.secondary)
                Spacer()
            }
            if let pending = model.clipboardPendingText {
                HStack {
                    Text(pending)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
        }
        .font(.caption)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var sidebarDeviceStatusBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Text(t("可用空间", "Available"))
                    .foregroundStyle(.secondary)
                Spacer()
                if let storage = model.selectedStorage {
                    Text("\(ByteCountFormatter.string(fromByteCount: Int64(storage.freeSpace), countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: Int64(storage.maxCapacity), countStyle: .file))")
                        .lineLimit(1)
                } else {
                    Text("--")
                }
            }
            HStack(spacing: 8) {
                Text("USB")
                    .foregroundStyle(.secondary)
                Spacer()
                Text(model.selectedDevice?.usbSpeed?.isEmpty == false ? (model.selectedDevice?.usbSpeed ?? "--") : "--")
                    .lineLimit(1)
            }
            HStack(spacing: 8) {
                Text(t("传输速度", "Rate"))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(model.selectedDevice?.usbEstimatedRateText ?? "--")
                    .lineLimit(1)
            }
            if let storage = model.selectedStorage, storage.maxCapacity > 0 {
                let used = storage.maxCapacity >= storage.freeSpace ? (storage.maxCapacity - storage.freeSpace) : 0
                ProgressView(value: Double(used), total: Double(storage.maxCapacity))
                    .progressViewStyle(.linear)
            }
        }
        .font(.caption)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var transferProgressBar: some View {
        HStack(spacing: 10) {
            if model.isUploading {
                ProgressView(value: model.uploadProgress, total: 1.0)
                    .progressViewStyle(.linear)
                Text(model.uploadProgressText.isEmpty ? t("上传中...", "Uploading...") : model.uploadProgressText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(progressDetailText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if model.isDownloading {
                ProgressView(value: model.downloadProgress, total: 1.0)
                    .progressViewStyle(.linear)
                Text(model.downloadProgressText.isEmpty ? t("下载中...", "Downloading...") : model.downloadProgressText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(downloadProgressDetailText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(t("传输就绪", "Transfer ready"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var downloadingView: some View {
        VStack(spacing: 18) {
            Spacer()
            Text(t("正在下载文件", "Downloading"))
                .font(.title2.weight(.semibold))
            ProgressView(value: model.downloadProgress, total: 1.0)
                .progressViewStyle(.linear)
                .frame(maxWidth: 520)
            Text(downloadProgressDetailText)
                .font(.body.monospacedDigit())
                .foregroundStyle(.secondary)
            Text(model.downloadProgressText.isEmpty ? t("请稍候...", "Please wait...") : model.downloadProgressText)
                .font(.caption)
                .foregroundStyle(.secondary)
            Button(model.isDownloadCancelling ? t("取消中...", "Canceling...") : t("取消下载", "Cancel download")) {
                model.cancelDownload()
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.isDownloadCancelling)
            Spacer()
        }
        .padding(24)
    }

    private var copyingView: some View {
        VStack(spacing: 18) {
            Spacer()
            Text(t("正在复制文件", "Copying"))
                .font(.title2.weight(.semibold))
            ProgressView(value: model.copyProgress, total: 1.0)
                .progressViewStyle(.linear)
                .frame(maxWidth: 520)
            Text("\(ByteCountFormatter.string(fromByteCount: Int64(model.copyBytesSent), countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: Int64(model.copyBytesTotal), countStyle: .file))")
                .font(.body.monospacedDigit())
                .foregroundStyle(.secondary)
            Text(model.copyProgressText.isEmpty ? t("请稍候...", "Please wait...") : model.copyProgressText)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(24)
    }

    private var showPreviewPane: Bool {
        guard let entry = model.selectedEntry, !entry.isFolder else { return false }
        return model.isImageFileName(entry.name) || model.isVideoFileName(entry.name)
    }

    @ViewBuilder
    private func rowMenu(for item: RemoteEntry) -> some View {
        if item.isFolder {
            Button {
                model.openFolder(item)
            } label: {
                menuItemLabel(t("打开", "Open"), icon: "folder", shortcut: "⌘↓")
            }
            Button { model.download(entry: item) } label: {
                menuItemLabel(t("下载", "Download"), icon: "square.and.arrow.down")
            }
                .disabled(!model.canDownload(item))
        } else {
            Button { model.download(entry: item) } label: {
                menuItemLabel(t("下载", "Download"), icon: "square.and.arrow.down")
            }
                .disabled(!model.canDownload(item))
        }
        Divider()
        Button {
            model.copy(entry: item)
        } label: {
            menuItemLabel(t("复制", "Copy"), icon: "doc.on.doc", shortcut: "⌘C")
        }
        Button {
            model.move(entry: item)
        } label: {
            menuItemLabel(t("剪切", "Cut"), icon: "scissors", shortcut: "⌘X")
        }
        Button {
            model.pasteClipboard()
        } label: {
            menuItemLabel(t("粘贴", "Paste"), icon: "doc.on.clipboard", shortcut: "⌘V")
        }
            .disabled(!model.hasClipboardEntry)
        Divider()
        Button {
            model.startRename(entry: item)
        } label: {
            menuItemLabel(t("重命名", "Rename"), icon: "pencil", shortcut: "↩")
        }
        Button(role: .destructive) {
            model.delete(entry: item)
        } label: {
            menuItemLabel(t("删除", "Delete"), icon: "trash", shortcut: "⌘⌫")
        }
        Divider()
        Text(item.isFolder ? "\(t("大小", "Size")): \(t("文件夹", "Folder"))" : "\(t("大小", "Size")): \(ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file))")
        Divider()
        Button { model.toggleAlbumVisibility() } label: {
            menuItemLabel(model.albumToggleTitle, icon: "photo.on.rectangle")
        }
    }

    private func handleFileDrop(providers: [NSItemProvider]) -> Bool {
        let candidates = providers.filter { $0.canLoadObject(ofClass: URL.self) }
        guard !candidates.isEmpty else { return false }

        final class URLCollector: @unchecked Sendable {
            private let lock = NSLock()
            private var urls: [URL] = []

            func append(_ url: URL) {
                lock.lock()
                urls.append(url)
                lock.unlock()
            }

            func snapshot() -> [URL] {
                lock.lock()
                defer { lock.unlock() }
                return urls
            }
        }

        let group = DispatchGroup()
        let collector = URLCollector()

        for provider in candidates {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { object, _ in
                defer { group.leave() }
                guard let url = object, url.isFileURL else { return }
                collector.append(url)
            }
        }

        group.notify(queue: .main) {
            let uniquePaths = Array(Set(collector.snapshot().map(\.path))).sorted()
            let urls = uniquePaths.map { URL(fileURLWithPath: $0) }
            model.uploadFiles(urls: urls)
        }
        return true
    }

    private var keyboardShortcutLayer: some View {
        HStack(spacing: 0) {
            Button("") {
                listFocused = true
                model.copySelected()
            }
                .keyboardShortcut("c", modifiers: [.command])
                .disabled(model.selectedEntry == nil)
            Button("") {
                listFocused = true
                model.moveSelected()
            }
                .keyboardShortcut("x", modifiers: [.command])
                .disabled(model.selectedEntry == nil)
            Button("") {
                listFocused = true
                model.pasteClipboard()
            }
                .keyboardShortcut("v", modifiers: [.command])
                .disabled(!model.hasClipboardEntry)
            Button("") {
                listFocused = true
                model.createFolderDefault()
            }
                .keyboardShortcut("n", modifiers: [.command])
            Button("") {
                listFocused = true
                model.moveSelection(up: true)
            }
                .keyboardShortcut(.upArrow, modifiers: [])
                .disabled(model.renamingEntryID != nil || model.entries.isEmpty)
            Button("") {
                listFocused = true
                model.moveSelection(up: false)
            }
                .keyboardShortcut(.downArrow, modifiers: [])
                .disabled(model.renamingEntryID != nil || model.entries.isEmpty)
            Button("") {
                listFocused = true
                model.deleteSelected()
            }
                .keyboardShortcut(.delete, modifiers: [.command])
                .disabled(model.selectedEntry == nil)
        }
        .labelsHidden()
        .opacity(0.001)
        .frame(width: 1, height: 1)
        .allowsHitTesting(false)
    }
}

private struct VideoPreviewPlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.showsFrameSteppingButtons = true
        view.videoGravity = .resizeAspect
        view.player = player
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
    }
}

private struct RowInteractionModifier: ViewModifier {
    let isEditingRow: Bool
    let onDragProvider: () -> NSItemProvider
    let onTap: () -> Void

    func body(content: Content) -> some View {
        if isEditingRow {
            content
        } else {
            content
                .onDrag { onDragProvider() }
                .onTapGesture { onTap() }
        }
    }
}

private struct FinderToolbarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        FinderToolbarButton(configuration: configuration)
    }

    private struct FinderToolbarButton: View {
        let configuration: ButtonStyle.Configuration
        @State private var isHovered = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.callout)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(backgroundColor)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .onHover { hovering in
                    isHovered = hovering
                }
                .foregroundStyle(foregroundColor)
                .opacity(overallOpacity)
                .scaleEffect(configuration.isPressed && isEnabled ? 0.98 : 1.0)
        }

        private var backgroundColor: Color {
            if !isEnabled {
                return Color.gray.opacity(0.12)
            }
            if configuration.role == .destructive {
                if configuration.isPressed { return Color.red.opacity(0.22) }
                if isHovered { return Color.red.opacity(0.14) }
                return Color.clear
            }
            if configuration.isPressed { return Color.secondary.opacity(0.22) }
            if isHovered { return Color.secondary.opacity(0.14) }
            return Color.clear
        }

        private var foregroundColor: Color {
            if !isEnabled { return .gray }
            if configuration.role == .destructive { return .red }
            return .primary
        }

        private var overallOpacity: Double {
            if !isEnabled { return 0.45 }
            return configuration.role == .destructive ? 0.95 : 1.0
        }
    }
}
