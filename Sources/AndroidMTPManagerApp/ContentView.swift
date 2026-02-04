import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var model: MTPViewModel
    @State private var isDropTargeted = false
    @FocusState private var renamingFieldID: UInt32?
    @FocusState private var listFocused: Bool

    var body: some View {
        Group {
            if model.showConnectDeviceOnly {
                connectDeviceView
            } else {
                NavigationSplitView {
                    sidebar
                } detail: {
                    Group {
                        if model.isTerminating {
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
                                statusBar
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
                                            Text("拖拽文件到这里，上传到当前目录")
                                                .font(.headline)
                                                .foregroundStyle(.blue)
                                        }
                                }
                            }
                            .overlay {
                                if model.isBusy {
                                    ProgressView("处理中...")
                                        .padding(12)
                                        .background(.thinMaterial)
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var connectDeviceView: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "externaldrive.badge.questionmark")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text("请连接设备")
                .font(.title2.weight(.semibold))
            Text(model.connectOnlyMessage)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 560)
            Button("刷新连接") {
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
            Text("MTP 正在被其他应用占用")
                .font(.title3.weight(.semibold))
            Text(model.mtpBusyMessage.isEmpty ? "请关闭其他 MTP 应用后，点击刷新连接。" : model.mtpBusyMessage)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 560)
            Button("刷新连接") {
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
            Text("应用正在退出")
                .font(.title3.weight(.semibold))
            Text("正在关闭 MTP 连接，请稍候...")
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(24)
    }

    private var uploadingView: some View {
        VStack(spacing: 18) {
            Spacer()
            Text("正在上传文件")
                .font(.title2.weight(.semibold))
            ProgressView(value: model.uploadProgress, total: 1.0)
                .progressViewStyle(.linear)
                .frame(maxWidth: 520)
            Text(progressDetailText)
                .font(.body.monospacedDigit())
                .foregroundStyle(.secondary)
            Text(model.uploadProgressText.isEmpty ? "请稍候..." : model.uploadProgressText)
                .font(.caption)
                .foregroundStyle(.secondary)
            Button(model.isUploadCancelling ? "取消中..." : "取消上传") {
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
        List {
            Section("设备") {
                ForEach(model.devices) { device in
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
                }
            }

            if let device = model.selectedDevice {
                Section("存储") {
                    ForEach(device.storages) { storage in
                        Button {
                            model.selectedStorage = storage
                            model.selectionChanged()
                        } label: {
                            HStack {
                                Image(systemName: "internaldrive")
                                Text(storage.description)
                                    .lineLimit(1)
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
        .navigationSplitViewColumnWidth(min: 220, ideal: 250)
        .overlay(alignment: .bottomLeading) {
            if let error = model.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(10)
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Button { model.goUp() } label: { Label("返回", systemImage: "chevron.left") }
                .keyboardShortcut(.upArrow, modifiers: [.command])
            Button { model.refreshCurrentDirectory() } label: { Label("刷新", systemImage: "arrow.clockwise") }
            Divider().frame(height: 14)
            Button { model.openOrDownloadSelected() } label: { Label("打开", systemImage: "folder") }
                .disabled(model.selectedEntry == nil)
                .keyboardShortcut(.downArrow, modifiers: [.command])
            Button { model.uploadFile() } label: { Label("上传", systemImage: "square.and.arrow.up") }
            Button { model.downloadSelected() } label: { Label("下载", systemImage: "square.and.arrow.down") }
                .disabled(model.selectedEntry == nil)
            Button { model.startRenameSelected() } label: { Label("重命名", systemImage: "pencil") }
                .disabled(model.selectedEntry == nil)
                .keyboardShortcut(.return, modifiers: [])
            Button(role: .destructive) { model.deleteSelected() } label: { Label("删除", systemImage: "trash") }
                .disabled(model.selectedEntry == nil)
            Picker("行高", selection: $model.rowDensity) {
                ForEach(RowDensity.allCases) { density in
                    Text(density.title).tag(density)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 220)
            Spacer()
        }
        .buttonStyle(.bordered)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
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
            sortHeader("名称", key: .name, width: nil, alignment: .leading)
            Spacer()
            sortHeader("类型", key: .type, width: 90, alignment: .leading)
            sortHeader("日期", key: .date, width: 150, alignment: .trailing)
            sortHeader("大小", key: .size, width: 120, alignment: .trailing)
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
                            .frame(width: 90, alignment: .leading)
                        Text(formatDate(item.modifiedAt))
                            .foregroundStyle(.secondary)
                            .frame(width: 150, alignment: .trailing)
                        Text(item.isFolder ? "--" : ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file))
                            .foregroundStyle(.secondary)
                            .frame(width: 120, alignment: .trailing)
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
                            model.selectEntry(item)
                            if model.renamingEntryID != nil, model.renamingEntryID != item.id {
                                model.cancelRename()
                            }
                        },
                        onDoubleTap: {
                            if item.isFolder {
                                model.openFolder(item)
                            } else {
                                model.download(entry: item)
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
        }
        .listStyle(.inset(alternatesRowBackgrounds: true))
        .focusable()
        .focused($listFocused)
        .onAppear { listFocused = true }
        .contextMenu {
            Button(model.albumToggleTitle) { model.toggleAlbumVisibility() }
            Button("新建文件") { model.createFileDefault() }
            Button {
                model.createFolderDefault()
            } label: {
                HStack {
                    Text("新建文件夹")
                    Spacer()
                    Text("⌘N").foregroundStyle(.secondary)
                }
            }
            Divider()
            Button {
                model.pasteClipboard()
            } label: {
                HStack {
                    Text("粘贴")
                    Spacer()
                    Text("⌘V").foregroundStyle(.secondary)
                }
            }
                .disabled(!model.hasClipboardEntry)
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
                .scaledToFill()
                .frame(width: imageSize, height: imageSize)
                .clipShape(RoundedRectangle(cornerRadius: 6))
        } else if model.isImageFileName(item.name) {
            Image(systemName: "photo")
                .resizable()
                .scaledToFit()
                .frame(width: imageSize, height: imageSize)
                .foregroundStyle(.secondary)
                .onAppear {
                    model.requestThumbnailIfNeeded(for: item)
                }
        } else {
            Image(systemName: "doc.fill")
                .resizable()
                .scaledToFit()
                .frame(width: docSize, height: docSize)
                .foregroundStyle(.secondary)
        }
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
            .frame(width: width, alignment: alignment)
        }
        .buttonStyle(.plain)
    }

    private func formatDate(_ timestamp: UInt64) -> String {
        guard timestamp > 0 else { return "--" }
        let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    private var previewPane: some View {
        VStack(spacing: 8) {
            Text("预览")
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
            } else if let message = model.previewError {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(12)
            } else {
                Text("选择图片文件后可预览")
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

    private var statusBar: some View {
        VStack(spacing: 6) {
            HStack {
                Text("\(model.entries.count) 项")
                    .foregroundStyle(.secondary)
                Spacer()
                if let storage = model.selectedStorage {
                    Text("可用 \(ByteCountFormatter.string(fromByteCount: Int64(storage.freeSpace), countStyle: .file)) / 总计 \(ByteCountFormatter.string(fromByteCount: Int64(storage.maxCapacity), countStyle: .file))")
                        .foregroundStyle(.secondary)
                }
                if let speed = model.selectedDevice?.usbSpeed, !speed.isEmpty {
                    Text("USB: \(speed)")
                        .foregroundStyle(.secondary)
                }
                if let estimated = model.selectedDevice?.usbEstimatedRateText {
                    Text(estimated)
                        .foregroundStyle(.secondary)
                }
            }
            if let storage = model.selectedStorage, storage.maxCapacity > 0 {
                let used = storage.maxCapacity >= storage.freeSpace ? (storage.maxCapacity - storage.freeSpace) : 0
                ProgressView(value: Double(used), total: Double(storage.maxCapacity))
                    .progressViewStyle(.linear)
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

    private var transferProgressBar: some View {
        HStack(spacing: 10) {
            if model.isUploading {
                ProgressView(value: model.uploadProgress, total: 1.0)
                    .progressViewStyle(.linear)
                Text(model.uploadProgressText.isEmpty ? "上传中..." : model.uploadProgressText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(progressDetailText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if model.isDownloading {
                ProgressView(value: model.downloadProgress, total: 1.0)
                    .progressViewStyle(.linear)
                Text(model.downloadProgressText.isEmpty ? "下载中..." : model.downloadProgressText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(downloadProgressDetailText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("传输就绪")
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
            Text("正在下载文件")
                .font(.title2.weight(.semibold))
            ProgressView(value: model.downloadProgress, total: 1.0)
                .progressViewStyle(.linear)
                .frame(maxWidth: 520)
            Text(downloadProgressDetailText)
                .font(.body.monospacedDigit())
                .foregroundStyle(.secondary)
            Text(model.downloadProgressText.isEmpty ? "请稍候..." : model.downloadProgressText)
                .font(.caption)
                .foregroundStyle(.secondary)
            Button(model.isDownloadCancelling ? "取消中..." : "取消下载") {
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
            Text("正在复制文件")
                .font(.title2.weight(.semibold))
            ProgressView(value: model.copyProgress, total: 1.0)
                .progressViewStyle(.linear)
                .frame(maxWidth: 520)
            Text("\(ByteCountFormatter.string(fromByteCount: Int64(model.copyBytesSent), countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: Int64(model.copyBytesTotal), countStyle: .file))")
                .font(.body.monospacedDigit())
                .foregroundStyle(.secondary)
            Text(model.copyProgressText.isEmpty ? "请稍候..." : model.copyProgressText)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(24)
    }

    private var showPreviewPane: Bool {
        guard let entry = model.selectedEntry, !entry.isFolder else { return false }
        return model.isImageFileName(entry.name)
    }

    @ViewBuilder
    private func rowMenu(for item: RemoteEntry) -> some View {
        Button(model.albumToggleTitle) { model.toggleAlbumVisibility() }
        Button("新建文件") { model.createFileDefault() }
        Divider()
        if item.isFolder {
            Button {
                model.openFolder(item)
            } label: {
                HStack {
                    Text("打开")
                    Spacer()
                    Text("⌘↓").foregroundStyle(.secondary)
                }
            }
        }
        Button {
            model.copy(entry: item)
        } label: {
            HStack {
                Text("复制")
                Spacer()
                Text("⌘C").foregroundStyle(.secondary)
            }
        }
        Button {
            model.move(entry: item)
        } label: {
            HStack {
                Text("剪切")
                Spacer()
                Text("⌘X").foregroundStyle(.secondary)
            }
        }
        Button {
            model.pasteClipboard()
        } label: {
            HStack {
                Text("粘贴")
                Spacer()
                Text("⌘V").foregroundStyle(.secondary)
            }
        }
            .disabled(!model.hasClipboardEntry)
        Divider()
        Button("下载") { model.download(entry: item) }
        Button {
            model.startRename(entry: item)
        } label: {
            HStack {
                Text("重命名")
                Spacer()
                Text("↩").foregroundStyle(.secondary)
            }
        }
        Button(role: .destructive) {
            model.delete(entry: item)
        } label: {
            HStack {
                Text("删除")
                Spacer()
                Text("⌘⌫").foregroundStyle(.secondary)
            }
        }
        Divider()
        Text(item.isFolder ? "大小: 文件夹" : "大小: \(ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file))")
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

private struct RowInteractionModifier: ViewModifier {
    let isEditingRow: Bool
    let onDragProvider: () -> NSItemProvider
    let onTap: () -> Void
    let onDoubleTap: () -> Void

    func body(content: Content) -> some View {
        if isEditingRow {
            content
        } else {
            content
                .onDrag { onDragProvider() }
                .onTapGesture { onTap() }
                .simultaneousGesture(TapGesture(count: 2).onEnded { onDoubleTap() })
        }
    }
}
