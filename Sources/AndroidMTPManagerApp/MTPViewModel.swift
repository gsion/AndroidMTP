import AppKit
import AVKit
import AVFoundation
import Darwin
import Foundation
import MTPBridge
import UniformTypeIdentifiers

struct StorageInfo: Codable, Identifiable, Hashable {
    let id: UInt32
    let description: String
    let freeSpace: UInt64
    let maxCapacity: UInt64
}

struct DeviceInfo: Codable, Identifiable, Hashable {
    let index: Int
    let name: String
    let usbSpeed: String?
    let storages: [StorageInfo]

    var id: Int { index }
    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Android Device \(index + 1)" : trimmed
    }

    var usbEstimatedRateText: String? {
        let i18n = LocalizationCenter.shared
        guard let speed = usbSpeed, !speed.isEmpty else { return nil }
        if speed.contains("Low-Speed") { return i18n.text("理论峰值约 0.19 MB/s", "Theoretical peak ~0.19 MB/s") }
        if speed.contains("Full-Speed") { return i18n.text("理论峰值约 1.5 MB/s", "Theoretical peak ~1.5 MB/s") }
        if speed.contains("High-Speed") { return i18n.text("理论峰值约 60 MB/s", "Theoretical peak ~60 MB/s") }
        if speed.contains("SuperSpeed+") { return i18n.text("理论峰值约 1250-2500 MB/s", "Theoretical peak ~1250-2500 MB/s") }
        if speed.contains("SuperSpeed") { return i18n.text("理论峰值约 625 MB/s", "Theoretical peak ~625 MB/s") }
        return nil
    }
}

struct RemoteEntry: Codable, Identifiable, Hashable {
    let id: UInt32
    let parentId: UInt32
    let storageId: UInt32
    let name: String
    let fileType: String
    let modifiedAt: UInt64
    let size: UInt64
    let isFolder: Bool

    var typeDisplay: String {
        if isFolder { return LocalizationCenter.shared.text("文件夹", "Folder") }
        let ext = URL(fileURLWithPath: name).pathExtension
        if !ext.isEmpty { return ext.uppercased() }
        return fileType
    }
}

struct Breadcrumb: Identifiable, Hashable {
    let id: UInt32
    let name: String
}

enum FileSortKey: String {
    case name
    case type
    case date
    case size
}

enum PasteMode {
    case copy
    case move
}

struct ClipboardEntry {
    let entry: RemoteEntry
    let mode: PasteMode
}

enum RowDensity: String, CaseIterable, Identifiable {
    case compact
    case normal
    case large
    case xlarge

    var id: String { rawValue }
    var title: String {
        let i18n = LocalizationCenter.shared
        switch self {
        case .compact: return i18n.text("紧凑", "Compact")
        case .normal: return i18n.text("标准", "Normal")
        case .large: return i18n.text("宽松", "Large")
        case .xlarge: return i18n.text("超大", "Extra Large")
        }
    }
    var rowHeight: CGFloat {
        switch self {
        case .compact: return 34
        case .normal: return 52
        case .large: return 72
        case .xlarge: return 92
        }
    }
    var imageIconSize: CGFloat {
        switch self {
        case .compact: return 20
        case .normal: return 32
        case .large: return 44
        case .xlarge: return 56
        }
    }
}

@MainActor
final class MTPViewModel: ObservableObject {
    private let rootObjectID: UInt32 = 0xFFFF_FFFF
    private let mtpQueue = DispatchQueue(label: "net.gsion.mtp.serial")
    private let progressDisplayThresholdBytes: UInt64 = 5 * 1024 * 1024
    private let videoThumbnailMaxBytes: UInt64 = 8 * 1024 * 1024
    private let apkThumbnailMaxBytes: UInt64 = 25 * 1024 * 1024

    @Published var devices: [DeviceInfo] = []
    @Published var selectedDevice: DeviceInfo?
    @Published var selectedStorage: StorageInfo?
    @Published var currentParentId: UInt32 = 0xFFFF_FFFF
    @Published var entries: [RemoteEntry] = []
    @Published var selectedEntry: RemoteEntry?
    @Published var showHiddenFiles = false
    @Published var errorMessage: String?
    @Published var isBusy = false
    @Published var breadcrumbs: [Breadcrumb] = [Breadcrumb(id: 0xFFFF_FFFF, name: LocalizationCenter.shared.text("根目录", "Root"))]
    @Published var renamingEntryID: UInt32?
    @Published var renameDraft: String = ""
    @Published var previewImage: NSImage?
    @Published var previewVideoURL: URL?
    @Published var previewPlayer: AVPlayer?
    @Published var previewError: String?
    @Published var previewName: String?
    @Published var sortKey: FileSortKey = .name
    @Published var sortAscending = true
    @Published var rowDensity: RowDensity = .compact
    @Published var thumbnailCache: [UInt32: NSImage] = [:]
    @Published var isUploading = false
    @Published var uploadProgress: Double = 0
    @Published var uploadProgressText: String = ""
    @Published var uploadBytesSent: UInt64 = 0
    @Published var uploadBytesTotal: UInt64 = 0
    @Published var isUploadCancelling = false
    @Published var isCopying = false
    @Published var copyProgress: Double = 0
    @Published var copyProgressText: String = ""
    @Published var copyBytesSent: UInt64 = 0
    @Published var copyBytesTotal: UInt64 = 0
    @Published var isDownloading = false
    @Published var isDownloadBlocking = false
    @Published var downloadProgress: Double = 0
    @Published var downloadProgressText: String = ""
    @Published var downloadBytesSent: UInt64 = 0
    @Published var downloadBytesTotal: UInt64 = 0
    @Published var isDownloadCancelling = false
    @Published var isMTPBusyBlocked = false
    @Published var mtpBusyMessage = ""
    @Published var isTerminating = false
    @Published var showConnectDeviceOnly = false
    @Published var connectOnlyMessage = LocalizationCenter.shared.text("未检测到 MTP 设备，请解锁手机并将 USB 用途切换到“文件传输”。", "No MTP device detected. Unlock your phone and switch USB mode to File Transfer.")

    private var navigationStack: [UInt32] = [0xFFFF_FFFF]
    private var previewRequestID: UInt64 = 0
    private var previewTempURL: URL?
    private var thumbnailLoading: Set<UInt32> = []
    private var terminationInProgress = false
    private var pendingSelectionID: UInt32?
    private var pendingSelectionName: String?
    private var lastVisitedFolderByParent: [UInt32: UInt32] = [:]
    private var lastTappedEntryID: UInt32?
    private var lastTapTime = Date.distantPast
    private let doubleTapThreshold: TimeInterval = 0.6
    @Published private var clipboardEntry: ClipboardEntry?
    @Published var hasClipboardEntry = false
    @Published var clipboardPendingText: String?
    var hasNoMediaInCurrentDirectory: Bool {
        entries.contains { !$0.isFolder && $0.name == ".nomedia" }
    }
    var albumToggleTitle: String {
        hasNoMediaInCurrentDirectory
            ? LocalizationCenter.shared.text("显示媒体", "Show media")
            : LocalizationCenter.shared.text("隐藏媒体", "Hide media")
    }

    func shutdownMTPAndExit(_ completion: @escaping @MainActor @Sendable () -> Void) {
        if terminationInProgress {
            completion()
            return
        }
        terminationInProgress = true
        isTerminating = true

        DispatchQueue.global(qos: .userInitiated).async {
            self.mtpQueue.sync {
                mtp_reset_session()
            }
            Task { @MainActor in
                completion()
            }
        }
    }

    func refreshDevices() {
        let i18n = LocalizationCenter.shared
        runBusy {
            mtp_reset_session()
            let raw = try callJSON { jsonOut, errOut in
                mtp_list_devices(jsonOut, errOut)
            }
            clearMTPBusyBlocked()
            showConnectDeviceOnly = false

            let decoded = try JSONDecoder().decode([DeviceInfo].self, from: Data(raw.utf8))
            if decoded.isEmpty {
                devices = []
                entries = []
                selectedDevice = nil
                selectedStorage = nil
                showConnectDeviceOnly = true
                connectOnlyMessage = i18n.text("未检测到 MTP 设备，请解锁手机并将 USB 用途切换到“文件传输”。", "No MTP device detected. Unlock your phone and switch USB mode to File Transfer.")
                return
            }

            devices = decoded

            if selectedDevice == nil || !decoded.contains(selectedDevice!) {
                selectedDevice = decoded.first
            }

            if let selectedDevice {
                if selectedStorage == nil || !selectedDevice.storages.contains(selectedStorage!) {
                    selectedStorage = selectedDevice.storages.first
                }
            }
            if selectedStorage == nil {
                entries = []
                showConnectDeviceOnly = true
                connectOnlyMessage = i18n.text("已检测到设备，但未检测到可用存储。请在手机上允许文件访问。", "Device detected, but no storage found. Please allow file access on your phone.")
                return
            }

            self.navigationStack = [self.rootObjectID]
            self.breadcrumbs = [Breadcrumb(id: self.rootObjectID, name: i18n.text("根目录", "Root"))]
            self.currentParentId = self.rootObjectID
            try refreshEntries()
        }
    }

    func ejectDevice(_ device: DeviceInfo) {
        let i18n = LocalizationCenter.shared
        runBusy {
            try callNoResult { errOut in
                mtp_eject_device(Int32(device.index), errOut)
            }

            mtp_reset_session()
            devices.removeAll { $0 == device }

            if selectedDevice == device {
                entries = []
                selectedDevice = nil
                selectedStorage = nil
                showConnectDeviceOnly = true
                connectOnlyMessage = i18n.text(
                    "设备已弹出（USB 已重置），请重新连接或点击刷新。",
                    "Device ejected (USB reset). Reconnect the device or click Refresh."
                )
            }
        }
    }

    func retryMTPConnection() {
        clearMTPBusyBlocked()
        refreshDevices()
    }

    func refreshLocalizedTexts() {
        let i18n = LocalizationCenter.shared
        if breadcrumbs.first?.id == rootObjectID {
            breadcrumbs[0] = Breadcrumb(id: rootObjectID, name: i18n.text("根目录", "Root"))
        }
        if showConnectDeviceOnly {
            connectOnlyMessage = selectedDevice == nil
                ? i18n.text("未检测到 MTP 设备，请解锁手机并将 USB 用途切换到“文件传输”。", "No MTP device detected. Unlock your phone and switch USB mode to File Transfer.")
                : i18n.text("已检测到设备，但未检测到可用存储。请在手机上允许文件访问。", "Device detected, but no storage found. Please allow file access on your phone.")
        }
        if isMTPBusyBlocked {
            mtpBusyMessage = i18n.text(
                "检测到 MTP 被其他应用占用或 USB 权限冲突（如 libusb_claim_interface=-3）。请关闭 Android File Transfer / OpenMTP / 图像捕获等程序后重试。",
                "MTP is busy or blocked by a USB permission conflict (e.g. libusb_claim_interface=-3). Close Android File Transfer / OpenMTP / Image Capture and retry."
            )
        }
        if let clipboardEntry {
            setClipboardEntry(clipboardEntry)
        }
        if isUploadCancelling {
            uploadProgressText = i18n.text("正在取消上传（等待当前文件完成）...", "Canceling upload (waiting for current file)...")
        }
        if isDownloadCancelling {
            downloadProgressText = i18n.text("正在取消下载（等待当前文件完成）...", "Canceling download (waiting for current file)...")
        }
    }

    func refreshCurrentDirectory() {
        runBusy {
            try refreshEntries()
        }
    }

    func refreshEntries() throws {
        let i18n = LocalizationCenter.shared
        guard let device = selectedDevice, let storage = selectedStorage else {
            entries = []
            showConnectDeviceOnly = true
            connectOnlyMessage = selectedDevice == nil
                ? i18n.text("未检测到 MTP 设备，请解锁手机并将 USB 用途切换到“文件传输”。", "No MTP device detected. Unlock your phone and switch USB mode to File Transfer.")
                : i18n.text("已检测到设备，但未检测到可用存储。请在手机上允许文件访问。", "Device detected, but no storage found. Please allow file access on your phone.")
            return
        }
        showConnectDeviceOnly = false

        let raw = try callJSON { jsonOut, errOut in
            mtp_list_entries(Int32(device.index), storage.id, currentParentId, jsonOut, errOut)
        }

        var decoded = try JSONDecoder().decode([RemoteEntry].self, from: Data(raw.utf8))
        decoded.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        entries = decoded
        thumbnailCache = [:]
        thumbnailLoading = []
        if let selectionID = pendingSelectionID,
           let target = decoded.first(where: { $0.id == selectionID }) {
            selectEntry(target)
        } else if let selectionName = pendingSelectionName,
                  let target = decoded.first(where: { $0.name == selectionName }) {
            selectEntry(target)
        } else {
            selectEntry(nil)
        }
        pendingSelectionID = nil
        pendingSelectionName = nil
        cancelRename()
    }

    private var visibleEntries: [RemoteEntry] {
        showHiddenFiles ? entries : entries.filter { !$0.name.hasPrefix(".") }
    }

    var visibleEntryCount: Int { visibleEntries.count }

    var sortedEntries: [RemoteEntry] {
        let ascending = sortAscending
        return visibleEntries.sorted { lhs, rhs in
            let cmp: ComparisonResult
            switch sortKey {
            case .name:
                cmp = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            case .type:
                cmp = lhs.typeDisplay.localizedCaseInsensitiveCompare(rhs.typeDisplay)
            case .date:
                if lhs.modifiedAt == rhs.modifiedAt {
                    cmp = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                } else {
                    cmp = lhs.modifiedAt < rhs.modifiedAt ? .orderedAscending : .orderedDescending
                }
            case .size:
                if lhs.size == rhs.size {
                    cmp = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                } else {
                    cmp = lhs.size < rhs.size ? .orderedAscending : .orderedDescending
                }
            }
            return ascending ? (cmp == .orderedAscending) : (cmp == .orderedDescending)
        }
    }

    func toggleSort(_ key: FileSortKey) {
        if sortKey == key {
            sortAscending.toggle()
        } else {
            sortKey = key
            sortAscending = true
        }
    }

    func openSelectedFolder() {
        guard let selectedEntry, selectedEntry.isFolder else { return }
        openFolder(selectedEntry)
    }

    func openOrDownloadSelected() {
        guard let selectedEntry else { return }
        if selectedEntry.isFolder {
            openFolder(selectedEntry)
        } else {
            download(entry: selectedEntry)
        }
    }

    func toggleHiddenFiles() {
        showHiddenFiles.toggle()
        selectEntry(nil)
    }

    var hiddenFilesToggleTitle: String {
        showHiddenFiles
            ? LocalizationCenter.shared.text("所有文件", "All files")
            : LocalizationCenter.shared.text("普通文件", "Regular files")
    }

    var hiddenFilesToggleToolbarTitle: String {
        showHiddenFiles
            ? LocalizationCenter.shared.text("所有", "All")
            : LocalizationCenter.shared.text("普通", "Regular")
    }

    var hiddenFilesToggleIcon: String {
        showHiddenFiles ? "eye" : "eye.slash"
    }

    var canGoUp: Bool {
        navigationStack.count > 1
    }

    func canDownload(_ entry: RemoteEntry) -> Bool {
        !(entry.name.hasPrefix(".") && !entry.isFolder)
    }

    func moveSelection(up: Bool) {
        let list = sortedEntries
        guard !list.isEmpty else { return }

        if let current = selectedEntry,
           let idx = list.firstIndex(where: { $0.id == current.id }) {
            let nextIndex = up ? max(0, idx - 1) : min(list.count - 1, idx + 1)
            selectEntry(list[nextIndex])
            return
        }

        selectEntry(up ? list[list.count - 1] : list[0])
    }

    func openFolder(_ entry: RemoteEntry) {
        guard entry.isFolder else { return }
        if let device = selectedDevice,
           let matchedStorage = device.storages.first(where: { $0.id == entry.storageId }),
           matchedStorage.id != selectedStorage?.id {
            selectedStorage = matchedStorage
        }
        navigationStack.append(entry.id)
        breadcrumbs.append(Breadcrumb(id: entry.id, name: entry.name))
        currentParentId = entry.id
        runBusy {
            try refreshEntries()
        }
    }

    func handlePrimaryTap(on entry: RemoteEntry) {
        let now = Date()
        let isDoubleTap = (lastTappedEntryID == entry.id) && (now.timeIntervalSince(lastTapTime) <= doubleTapThreshold)
        lastTappedEntryID = entry.id
        lastTapTime = now

        if isDoubleTap {
            if entry.isFolder {
                openFolder(entry)
            } else {
                download(entry: entry)
            }
            lastTappedEntryID = nil
            lastTapTime = .distantPast
            return
        }
        selectEntry(entry)
    }

    func selectionChanged() {
        let i18n = LocalizationCenter.shared
        navigationStack = [rootObjectID]
        breadcrumbs = [Breadcrumb(id: rootObjectID, name: i18n.text("根目录", "Root"))]
        currentParentId = rootObjectID
        runBusy {
            try refreshEntries()
        }
    }

    func goUp() {
        if navigationStack.count <= 1 {
            return
        }
        let leavingFolderID = navigationStack.removeLast()
        let leavingFolderName = breadcrumbs.last?.name
        if breadcrumbs.count > 1 {
            breadcrumbs.removeLast()
        }
        currentParentId = navigationStack.last ?? rootObjectID
        lastVisitedFolderByParent[currentParentId] = leavingFolderID
        pendingSelectionID = leavingFolderID
        pendingSelectionName = leavingFolderName
        runBusy { try refreshEntries() }
    }

    func openBreadcrumb(at index: Int) {
        guard index >= 0, index < breadcrumbs.count else { return }
        let oldStack = navigationStack
        let oldBreadcrumbs = breadcrumbs
        navigationStack = Array(navigationStack.prefix(index + 1))
        breadcrumbs = Array(breadcrumbs.prefix(index + 1))
        currentParentId = navigationStack.last ?? rootObjectID
        if oldStack.count > index + 1 {
            let leavingFolderID = oldStack[index + 1]
            let leavingFolderName = oldBreadcrumbs[index + 1].name
            lastVisitedFolderByParent[currentParentId] = leavingFolderID
            pendingSelectionID = leavingFolderID
            pendingSelectionName = leavingFolderName
        } else if let remembered = lastVisitedFolderByParent[currentParentId] {
            pendingSelectionID = remembered
            pendingSelectionName = nil
        }
        runBusy { try refreshEntries() }
    }

    func deleteSelected() {
        guard let device = selectedDevice, let selectedEntry else { return }
        delete(entry: selectedEntry, on: device)
    }

    func delete(entry: RemoteEntry) {
        guard let device = selectedDevice else { return }
        delete(entry: entry, on: device)
    }

    func copySelected() {
        guard let selectedEntry else { return }
        setClipboardEntry(ClipboardEntry(entry: selectedEntry, mode: .copy))
    }

    func moveSelected() {
        guard let selectedEntry else { return }
        setClipboardEntry(ClipboardEntry(entry: selectedEntry, mode: .move))
    }

    func copy(entry: RemoteEntry) {
        setClipboardEntry(ClipboardEntry(entry: entry, mode: .copy))
    }

    func move(entry: RemoteEntry) {
        setClipboardEntry(ClipboardEntry(entry: entry, mode: .move))
    }

    func pasteClipboard() {
        guard
            let payload = clipboardEntry,
            let device = selectedDevice,
            let storage = selectedStorage
        else { return }

        if isUploading || isDownloading || isCopying { return }
        if payload.entry.parentId == currentParentId && payload.entry.storageId == storage.id {
            errorMessage = LocalizationCenter.shared.text("目标目录与源目录相同", "Target folder is the same as source folder")
            return
        }

        let deviceIndex = Int32(device.index)
        switch payload.mode {
        case .move:
            runBusy {
                try callNoResult { errOut in
                    mtp_move_object(deviceIndex, payload.entry.id, storage.id, currentParentId, errOut)
                }
                setClipboardEntry(nil)
                try refreshEntries()
            }
        case .copy:
            isCopying = true
            copyProgress = 0
            copyProgressText = LocalizationCenter.shared.text("准备复制...", "Preparing copy...")
            copyBytesSent = 0
            copyBytesTotal = max(UInt64(1), payload.entry.size)
            let targetParentID = currentParentId

            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self else { return }
                do {
                    func listEntries(storageID: UInt32, parentID: UInt32) throws -> [RemoteEntry] {
                        var jsonOut: UnsafeMutablePointer<CChar>?
                        var errOut: UnsafeMutablePointer<CChar>?
                        let code: Int32 = self.mtpQueue.sync {
                            mtp_list_entries(deviceIndex, storageID, parentID, &jsonOut, &errOut)
                        }
                        defer {
                            if let jsonOut { mtp_free_string(jsonOut) }
                            if let errOut { mtp_free_string(errOut) }
                        }
                        if code != 0 {
                            let message = errOut.map { String(cString: $0) } ?? LocalizationCenter.shared.text("读取目录失败", "Failed to read directory")
                            throw NSError(domain: "MTP", code: Int(code), userInfo: [NSLocalizedDescriptionKey: message])
                        }
                        guard let jsonOut else { return [] }
                        return try JSONDecoder().decode([RemoteEntry].self, from: Data(String(cString: jsonOut).utf8))
                    }

                    func totalSize(for node: RemoteEntry) throws -> UInt64 {
                        if !node.isFolder { return max(UInt64(1), node.size) }
                        let children = try listEntries(storageID: node.storageId, parentID: node.id)
                        if children.isEmpty { return 1 }
                        return try children.reduce(UInt64(0)) { partial, child in
                            try partial + totalSize(for: child)
                        }
                    }

                    func copyNode(_ node: RemoteEntry, toParent parentID: UInt32, done: inout UInt64) throws {
                        if node.isFolder {
                            var folderID: UInt32 = 0
                            var errOut: UnsafeMutablePointer<CChar>?
                            let code: Int32 = self.mtpQueue.sync {
                                node.name.withCString { folderName in
                                    mtp_create_folder(deviceIndex, storage.id, parentID, folderName, &folderID, &errOut)
                                }
                            }
                            let message = errOut.map { String(cString: $0) }
                            if let errOut { mtp_free_string(errOut) }
                            if code != 0 {
                                throw NSError(domain: "MTP", code: Int(code), userInfo: [NSLocalizedDescriptionKey: message ?? "\(LocalizationCenter.shared.text("创建文件夹失败", "Failed to create folder")): \(node.name)"])
                            }
                            let children = try listEntries(storageID: node.storageId, parentID: node.id)
                            for child in children {
                                try copyNode(child, toParent: folderID, done: &done)
                            }
                        } else {
                            var errOut: UnsafeMutablePointer<CChar>?
                            let code: Int32 = self.mtpQueue.sync {
                                mtp_copy_object(deviceIndex, node.id, storage.id, parentID, &errOut)
                            }
                            let message = errOut.map { String(cString: $0) }
                            if let errOut { mtp_free_string(errOut) }
                            if code != 0 {
                                throw NSError(domain: "MTP", code: Int(code), userInfo: [NSLocalizedDescriptionKey: message ?? "\(LocalizationCenter.shared.text("复制失败", "Copy failed")): \(node.name)"])
                            }
                            done += max(UInt64(1), node.size)
                            let sent = done
                            Task { @MainActor [weak self] in
                                guard let self else { return }
                                self.copyProgressText = LocalizationCenter.shared.text("复制中...", "Copying...")
                                self.copyBytesSent = sent
                                self.copyProgress = min(1.0, Double(sent) / Double(max(UInt64(1), self.copyBytesTotal)))
                            }
                        }
                    }

                    let total = try totalSize(for: payload.entry)
                    Task { @MainActor [weak self] in
                        self?.copyBytesTotal = max(UInt64(1), total)
                    }
                    var done: UInt64 = 0
                    try copyNode(payload.entry, toParent: targetParentID, done: &done)

                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.isCopying = false
                        self.copyProgress = 1
                        self.copyProgressText = ""
                        self.setClipboardEntry(nil)
                        self.refreshCurrentDirectory()
                    }
                } catch {
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.isCopying = false
                        self.copyProgress = 0
                        self.copyProgressText = ""
                        self.errorMessage = error.localizedDescription
                    }
                }
            }
        }
    }

    private func delete(entry: RemoteEntry, on device: DeviceInfo) {
        selectEntry(entry)

        let alert = NSAlert()
        alert.messageText = LocalizationCenter.shared.text("确认删除?", "Confirm deletion?")
        alert.informativeText = "\(LocalizationCenter.shared.text("将删除", "Will delete")) \(entry.name)"
        if let icon = NSImage(
            systemSymbolName: entry.isFolder ? "folder.fill" : "doc.fill",
            accessibilityDescription: nil
        ) {
            alert.icon = icon
        }
        alert.addButton(withTitle: LocalizationCenter.shared.text("删除", "Delete"))
        alert.addButton(withTitle: LocalizationCenter.shared.text("取消", "Cancel"))
        if alert.runModal() != .alertFirstButtonReturn { return }

        runBusy {
            try callNoResult { errOut in
                mtp_delete_object(Int32(device.index), entry.id, errOut)
            }
            try refreshEntries()
        }
    }

    func startRenameSelected() {
        guard let selectedEntry else { return }
        startRename(entry: selectedEntry)
    }

    func startRename(entry: RemoteEntry) {
        selectEntry(entry)
        renamingEntryID = entry.id
        renameDraft = entry.name
    }

    func cancelRename() {
        renamingEntryID = nil
        renameDraft = ""
    }

    func submitRename() {
        guard
            let device = selectedDevice,
            let entryID = renamingEntryID,
            let entry = entries.first(where: { $0.id == entryID })
        else {
            cancelRename()
            return
        }

        let newName = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if newName.isEmpty || newName == entry.name {
            cancelRename()
            return
        }
        cancelRename()

        runBusy {
            try callNoResult { errOut in
                mtp_rename_object(Int32(device.index), entry.id, newName, errOut)
            }
            pendingSelectionID = entry.id
            pendingSelectionName = newName
            try refreshEntries()
        }
    }

    func uploadFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        if panel.runModal() != .OK || panel.url == nil { return }
        uploadFiles(urls: panel.urls)
    }

    func createFolderDefault() {
        guard let device = selectedDevice, let storage = selectedStorage else { return }
        let defaultName = LocalizationCenter.shared.text("新建文件夹", "New Folder")
        runBusy {
            let newFolderID = try callUInt32 { idOut, errOut in
                mtp_create_folder(Int32(device.index), storage.id, currentParentId, defaultName, idOut, errOut)
            }
            pendingSelectionID = newFolderID
            pendingSelectionName = defaultName
            try refreshEntries()
        }
    }

    func createFileDefault() {
        createEmptyRemoteFile(named: LocalizationCenter.shared.text("新建文件", "New File"))
    }

    func createNoMediaFile() {
        guard let device = selectedDevice, let storage = selectedStorage else { return }
        let tempRemoteName = "tmp-\(Int(Date().timeIntervalSince1970))"
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("mtp-empty-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: tempURL.path, contents: Data(), attributes: nil)

        runBusy {
            defer { try? FileManager.default.removeItem(at: tempURL) }
            try callNoResult { errOut in
                tempURL.path.withCString { localPath in
                    tempRemoteName.withCString { remoteName in
                        mtp_upload_file(Int32(device.index), storage.id, currentParentId, localPath, remoteName, errOut)
                    }
                }
            }
            try refreshEntries()
            guard let created = entries.first(where: { !$0.isFolder && $0.name == tempRemoteName }) else {
                throw NSError(domain: "MTP", code: -1, userInfo: [NSLocalizedDescriptionKey: LocalizationCenter.shared.text("创建 .nomedia 失败", "Failed to create .nomedia")])
            }
            try callNoResult { errOut in
                mtp_rename_object(Int32(device.index), created.id, ".nomedia", errOut)
            }
            try refreshEntries()
        }
    }

    func toggleAlbumVisibility() {
        if hasNoMediaInCurrentDirectory {
            guard let device = selectedDevice, let noMedia = entries.first(where: { !$0.isFolder && $0.name == ".nomedia" }) else { return }
            runBusy {
                try callNoResult { errOut in
                    mtp_delete_object(Int32(device.index), noMedia.id, errOut)
                }
                try refreshEntries()
            }
        } else {
            createNoMediaFile()
        }
    }

    private func createEmptyRemoteFile(named remoteName: String) {
        guard let device = selectedDevice, let storage = selectedStorage else { return }
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("mtp-empty-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: tempURL.path, contents: Data(), attributes: nil)

        runBusy {
            defer { try? FileManager.default.removeItem(at: tempURL) }
            try callNoResult { errOut in
                tempURL.path.withCString { localPath in
                    remoteName.withCString { name in
                        mtp_upload_file(Int32(device.index), storage.id, currentParentId, localPath, name, errOut)
                    }
                }
            }
            try refreshEntries()
        }
    }

    func uploadFiles(urls: [URL]) {
        guard let device = selectedDevice, let storage = selectedStorage else { return }
        let filtered = urls.filter { $0.isFileURL }
        guard !filtered.isEmpty else { return }
        if isUploading { return }

        let deviceIndex = Int32(device.index)
        let storageID = storage.id
        let parentId = currentParentId
        let queue = mtpQueue
        let nodes = filtered

        var totalBytes: UInt64 = 0
        for url in nodes {
            totalBytes += directoryPayloadSize(url, fileManager: FileManager.default)
        }
        if totalBytes == 0 { totalBytes = UInt64(nodes.count) }
        let totalFiles = max(1, flattenFileCount(urls: nodes, fileManager: FileManager.default))

        isUploading = true
        isUploadCancelling = false
        uploadProgress = 0
        uploadProgressText = LocalizationCenter.shared.text("准备上传...", "Preparing upload...")
        uploadBytesSent = 0
        uploadBytesTotal = totalBytes
        mtp_upload_progress_begin(totalBytes)
        startUploadProgressPolling()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            var doneBytes: UInt64 = 0
            var createdRootObjectIDs: [UInt32] = []

            var uploadedCount = 0

            func uploadNode(_ localURL: URL, remoteParent: UInt32, isRoot: Bool) throws {
                if mtp_upload_cancel_requested() != 0 {
                    throw NSError(domain: "MTP", code: -2, userInfo: [NSLocalizedDescriptionKey: LocalizationCenter.shared.text("上传已取消", "Upload canceled")])
                }
                let fm = FileManager.default
                var isDir = ObjCBool(false)
                let exists = fm.fileExists(atPath: localURL.path, isDirectory: &isDir)
                guard exists else { return }

                if isDir.boolValue {
                    var folderID: UInt32 = 0
                    var errOut: UnsafeMutablePointer<CChar>?
                    let createCode: Int32 = queue.sync {
                        localURL.lastPathComponent.withCString { name in
                            mtp_create_folder(deviceIndex, storageID, remoteParent, name, &folderID, &errOut)
                        }
                    }
                    let createError = errOut.map { String(cString: $0) }
                    if let errOut { mtp_free_string(errOut) }
                    if createCode != 0 {
                        throw NSError(domain: "MTP", code: Int(createCode), userInfo: [NSLocalizedDescriptionKey: createError ?? "\(LocalizationCenter.shared.text("创建文件夹失败", "Failed to create folder")): \(localURL.lastPathComponent)"])
                    }
                    if isRoot {
                        createdRootObjectIDs.append(folderID)
                    }

                    let children = (try? fm.contentsOfDirectory(at: localURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                    for child in children.sorted(by: { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }) {
                        try uploadNode(child, remoteParent: folderID, isRoot: false)
                    }
                    return
                }

                var fileBytes: UInt64 = 1
                if let attrs = try? fm.attributesOfItem(atPath: localURL.path),
                   let size = attrs[.size] as? NSNumber {
                    fileBytes = max(1, size.uint64Value)
                }

                mtp_upload_progress_set_uploaded(doneBytes)
                var errOut: UnsafeMutablePointer<CChar>?
                var newObjectID: UInt32 = 0
                let code: Int32 = queue.sync {
                    localURL.path.withCString { localPath in
                        localURL.lastPathComponent.withCString { remoteName in
                            mtp_upload_file_with_id(deviceIndex, storageID, remoteParent, localPath, remoteName, &newObjectID, &errOut)
                        }
                    }
                }
                let errorMessage = errOut.map { String(cString: $0) }
                if let errOut { mtp_free_string(errOut) }
                if code != 0 {
                    throw NSError(domain: "MTP", code: Int(code), userInfo: [NSLocalizedDescriptionKey: errorMessage ?? "\(LocalizationCenter.shared.text("上传失败", "Upload failed")): \(localURL.lastPathComponent)"])
                }
                if isRoot, newObjectID != 0 {
                    createdRootObjectIDs.append(newObjectID)
                }

                doneBytes += fileBytes
                uploadedCount += 1
                mtp_upload_progress_set_uploaded(doneBytes)
                let progressCount = uploadedCount
                Task { @MainActor [weak self] in
                    self?.uploadProgressText = "\(LocalizationCenter.shared.text("上传中", "Uploading")) \(progressCount)/\(totalFiles)"
                }
            }

            do {
                for root in nodes.sorted(by: { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }) {
                    try uploadNode(root, remoteParent: parentId, isRoot: true)
                    if mtp_upload_cancel_requested() != 0 {
                        throw NSError(domain: "MTP", code: -2, userInfo: [NSLocalizedDescriptionKey: LocalizationCenter.shared.text("上传已取消", "Upload canceled")])
                    }
                }
            } catch {
                mtp_upload_progress_end()
                let isCancelled = (error as NSError).code == -2 || mtp_upload_cancel_requested() != 0
                if isCancelled {
                    for objectID in createdRootObjectIDs.reversed() {
                        var deleteErr: UnsafeMutablePointer<CChar>?
                        _ = queue.sync {
                            mtp_delete_object(deviceIndex, objectID, &deleteErr)
                        }
                        if let deleteErr { mtp_free_string(deleteErr) }
                    }
                }
                Task { @MainActor [weak self] in
                    self?.isUploading = false
                    self?.isUploadCancelling = false
                    self?.uploadProgress = 0
                    self?.uploadProgressText = ""
                    if isCancelled {
                        self?.errorMessage = nil
                        self?.refreshCurrentDirectory()
                    } else {
                        self?.errorMessage = error.localizedDescription
                    }
                }
                return
            }

            mtp_upload_progress_end()
            Task { @MainActor [weak self] in
                self?.isUploading = false
                self?.isUploadCancelling = false
                self?.uploadProgress = 1
                self?.uploadProgressText = ""
                self?.refreshCurrentDirectory()
            }
        }
    }

    private func directoryPayloadSize(_ url: URL, fileManager: FileManager) -> UInt64 {
        var isDir = ObjCBool(false)
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            if let attrs = try? fileManager.attributesOfItem(atPath: url.path),
               let size = attrs[.size] as? NSNumber {
                return max(1, size.uint64Value)
            }
            return 1
        }
        let children = (try? fileManager.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return children.reduce(0) { $0 + directoryPayloadSize($1, fileManager: fileManager) }
    }

    private func flattenFileCount(urls: [URL], fileManager: FileManager) -> Int {
        var count = 0
        for url in urls {
            var isDir = ObjCBool(false)
            guard fileManager.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let children = (try? fileManager.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                count += flattenFileCount(urls: children, fileManager: fileManager)
            } else {
                count += 1
            }
        }
        return count
    }

    func downloadSelected() {
        guard let device = selectedDevice, let selectedEntry else { return }
        guard canDownload(selectedEntry) else {
            errorMessage = LocalizationCenter.shared.text("以 . 开头的文件禁止下载", "Files starting with '.' cannot be downloaded")
            return
        }
        download(entry: selectedEntry, on: device)
    }

    func download(entry: RemoteEntry) {
        guard canDownload(entry) else {
            errorMessage = LocalizationCenter.shared.text("以 . 开头的文件禁止下载", "Files starting with '.' cannot be downloaded")
            return
        }
        guard let device = selectedDevice else { return }
        download(entry: entry, on: device)
    }

    func cancelUpload() {
        guard isUploading, !isUploadCancelling else { return }
        isUploadCancelling = true
        uploadProgressText = LocalizationCenter.shared.text("正在取消上传（等待当前文件完成）...", "Canceling upload (waiting for current file)...")
        mtp_upload_cancel_request()
    }

    func cancelDownload() {
        guard isDownloading, !isDownloadCancelling else { return }
        isDownloadCancelling = true
        downloadProgressText = LocalizationCenter.shared.text("正在取消下载（等待当前文件完成）...", "Canceling download (waiting for current file)...")
        mtp_download_cancel_request()
    }

    private func download(entry: RemoteEntry, on device: DeviceInfo) {
        if isDownloading { return }

        let destination: URL
        if entry.isFolder {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.allowsMultipleSelection = false
            panel.prompt = LocalizationCenter.shared.text("选择", "Choose")
            if panel.runModal() != .OK || panel.url == nil { return }
            destination = panel.url!.appendingPathComponent(entry.name, isDirectory: true)
        } else {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = entry.name
            if panel.runModal() != .OK || panel.url == nil { return }
            destination = panel.url!
        }

        let deviceIndex = Int32(device.index)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }

            func listEntries(storageID: UInt32, parentID: UInt32) throws -> [RemoteEntry] {
                var jsonOut: UnsafeMutablePointer<CChar>?
                var errOut: UnsafeMutablePointer<CChar>?
                let code: Int32 = self.mtpQueue.sync {
                    mtp_list_entries(deviceIndex, storageID, parentID, &jsonOut, &errOut)
                }
                defer {
                    if let jsonOut { mtp_free_string(jsonOut) }
                    if let errOut { mtp_free_string(errOut) }
                }
                if code != 0 {
                    let message = errOut.map { String(cString: $0) } ?? LocalizationCenter.shared.text("读取目录失败", "Failed to read directory")
                    throw NSError(domain: "MTP", code: Int(code), userInfo: [NSLocalizedDescriptionKey: message])
                }
                guard let jsonOut else { return [] }
                return try JSONDecoder().decode([RemoteEntry].self, from: Data(String(cString: jsonOut).utf8))
            }

            func stats(for node: RemoteEntry) throws -> UInt64 {
                if !node.isFolder { return max(UInt64(1), node.size) }
                let children = try listEntries(storageID: node.storageId, parentID: node.id)
                if children.isEmpty { return 1 }
                return try children.reduce(UInt64(0)) { partial, child in
                    try partial + stats(for: child)
                }
            }

            func downloadFile(_ file: RemoteEntry, to localURL: URL, doneBytes: inout UInt64, shouldShowProgress: Bool) throws {
                if mtp_download_cancel_requested() != 0 {
                    throw NSError(domain: "MTP", code: -2, userInfo: [NSLocalizedDescriptionKey: LocalizationCenter.shared.text("下载已取消", "Download canceled")])
                }
                if shouldShowProgress {
                    mtp_download_progress_set_downloaded(doneBytes)
                }
                var errOut: UnsafeMutablePointer<CChar>?
                let code: Int32 = self.mtpQueue.sync {
                    localURL.path.withCString { path in
                        mtp_download_file(deviceIndex, file.id, path, &errOut)
                    }
                }
                let errorMessage = errOut.map { String(cString: $0) }
                if let errOut { mtp_free_string(errOut) }
                if code != 0 {
                    throw NSError(domain: "MTP", code: Int(code), userInfo: [NSLocalizedDescriptionKey: errorMessage ?? "\(LocalizationCenter.shared.text("下载失败", "Download failed")): \(file.name)"])
                }
                doneBytes += max(UInt64(1), file.size)
                if shouldShowProgress {
                    mtp_download_progress_set_downloaded(doneBytes)
                }
                if mtp_download_cancel_requested() != 0 {
                    throw NSError(domain: "MTP", code: -2, userInfo: [NSLocalizedDescriptionKey: LocalizationCenter.shared.text("下载已取消", "Download canceled")])
                }
            }

            func exportFolder(_ folder: RemoteEntry, to localURL: URL, doneBytes: inout UInt64, shouldShowProgress: Bool) throws {
                if mtp_download_cancel_requested() != 0 {
                    throw NSError(domain: "MTP", code: -2, userInfo: [NSLocalizedDescriptionKey: LocalizationCenter.shared.text("下载已取消", "Download canceled")])
                }
                let children = try listEntries(storageID: folder.storageId, parentID: folder.id)
                try FileManager.default.createDirectory(at: localURL, withIntermediateDirectories: true)
                for child in children {
                    let childURL = localURL.appendingPathComponent(child.name, isDirectory: child.isFolder)
                    if child.isFolder {
                        try exportFolder(child, to: childURL, doneBytes: &doneBytes, shouldShowProgress: shouldShowProgress)
                    } else {
                        try downloadFile(child, to: childURL, doneBytes: &doneBytes, shouldShowProgress: shouldShowProgress)
                    }
                    if mtp_download_cancel_requested() != 0 {
                        throw NSError(domain: "MTP", code: -2, userInfo: [NSLocalizedDescriptionKey: LocalizationCenter.shared.text("下载已取消", "Download canceled")])
                    }
                }
            }

            do {
                let totalBytes = try stats(for: entry)
                let shouldShowProgress = totalBytes >= self.progressDisplayThresholdBytes
                if shouldShowProgress {
                    Task { @MainActor [weak self] in
                        self?.beginDownloadProgress(totalBytes: totalBytes, blocking: true)
                    }
                }

                var doneBytes: UInt64 = 0
                if entry.isFolder {
                    try exportFolder(entry, to: destination, doneBytes: &doneBytes, shouldShowProgress: shouldShowProgress)
                } else {
                    try downloadFile(entry, to: destination, doneBytes: &doneBytes, shouldShowProgress: shouldShowProgress)
                }
                if mtp_download_cancel_requested() != 0 {
                    throw NSError(domain: "MTP", code: -2, userInfo: [NSLocalizedDescriptionKey: LocalizationCenter.shared.text("下载已取消", "Download canceled")])
                }

                if shouldShowProgress {
                    Task { @MainActor [weak self] in
                        self?.endDownloadProgress(success: true)
                    }
                }
            } catch {
                let isCancelled = (error as NSError).code == -2 || mtp_download_cancel_requested() != 0
                if isCancelled {
                    try? FileManager.default.removeItem(at: destination)
                }
                Task { @MainActor [weak self] in
                    if self?.isDownloading == true {
                        self?.endDownloadProgress(success: false)
                    }
                    self?.isDownloadCancelling = false
                    if isCancelled {
                        self?.errorMessage = nil
                    } else {
                        self?.errorMessage = error.localizedDescription
                    }
                }
            }
        }
    }

    private func runBusy(_ work: () throws -> Void) {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        do {
            try work()
        } catch {
            let message = error.localizedDescription
            if isBusyByOtherAppError(message) {
                isMTPBusyBlocked = true
                mtpBusyMessage = LocalizationCenter.shared.text(
                    "检测到 MTP 被其他应用占用或 USB 权限冲突（如 libusb_claim_interface=-3）。请关闭 Android File Transfer / OpenMTP / 图像捕获等程序后重试。",
                    "MTP is busy or blocked by a USB permission conflict (e.g. libusb_claim_interface=-3). Close Android File Transfer / OpenMTP / Image Capture and retry."
                )
                showConnectDeviceOnly = false
                errorMessage = nil
            } else if isNoDeviceError(message) {
                showConnectDeviceOnly = true
                devices = []
                entries = []
                selectedDevice = nil
                selectedStorage = nil
                connectOnlyMessage = LocalizationCenter.shared.text(
                    "未检测到 MTP 设备，请解锁手机并将 USB 用途切换到“文件传输”。",
                    "No MTP device detected. Unlock your phone and switch USB mode to File Transfer."
                )
                errorMessage = nil
            } else {
                errorMessage = message
            }
        }
    }

    private func clearMTPBusyBlocked() {
        isMTPBusyBlocked = false
        mtpBusyMessage = ""
    }

    private func isBusyByOtherAppError(_ message: String) -> Bool {
        let patterns = [
            "libusb_claim_interface",
            "libusb_claim_interface() = -3",
            "Unable to initialize device",
            "Result too large",
            "读取设备存储信息失败。libmtp=",
            "PTP Layer error 02fe",
            "could not get object handles",
            "被其他应用占用",
            "设备被占用",
            "权限冲突",
            "Access denied",
            "LIBMTP PANIC",
            "Resource busy",
            "busy"
        ]
        return patterns.contains { message.localizedCaseInsensitiveContains($0) }
    }

    private func isNoDeviceError(_ message: String) -> Bool {
        let patterns = [
            "未检测到 MTP 设备",
            "请确认手机已解锁并启用文件传输模式",
            "No MTP devices"
        ]
        return patterns.contains { message.localizedCaseInsensitiveContains($0) }
    }

    private func startUploadProgressPolling() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            while true {
                var sent: UInt64 = 0
                var total: UInt64 = 0
                var active: Int32 = 0
                _ = mtp_upload_progress_get(&sent, &total, &active)

                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.uploadBytesSent = sent
                    self.uploadBytesTotal = total
                    if total > 0 {
                        self.uploadProgress = min(1.0, Double(sent) / Double(total))
                    } else {
                        self.uploadProgress = 0
                    }
                }

                if active == 0 { break }
                usleep(120_000)
            }
        }
    }

    private func startDownloadProgressPolling() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            while true {
                var sent: UInt64 = 0
                var total: UInt64 = 0
                var active: Int32 = 0
                _ = mtp_download_progress_get(&sent, &total, &active)

                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.downloadBytesSent = sent
                    self.downloadBytesTotal = total
                    if total > 0 {
                        self.downloadProgress = min(1.0, Double(sent) / Double(total))
                    } else {
                        self.downloadProgress = 0
                    }
                }

                if active == 0 { break }
                usleep(120_000)
            }
        }
    }

    @MainActor
    private func beginDownloadProgress(totalBytes: UInt64, blocking: Bool) {
        isDownloading = true
        isDownloadCancelling = false
        isDownloadBlocking = blocking
        downloadProgress = 0
        downloadProgressText = LocalizationCenter.shared.text("准备下载...", "Preparing download...")
        downloadBytesSent = 0
        downloadBytesTotal = totalBytes
        mtp_download_progress_begin(totalBytes)
        startDownloadProgressPolling()
    }

    @MainActor
    private func endDownloadProgress(success: Bool) {
        mtp_download_progress_end()
        isDownloading = false
        isDownloadCancelling = false
        isDownloadBlocking = false
        downloadProgressText = ""
        downloadProgress = success ? 1 : 0
    }

    func selectEntry(_ entry: RemoteEntry?) {
        selectedEntry = entry
        updatePreview(for: entry)
    }

    private func updatePreview(for entry: RemoteEntry?) {
        previewRequestID &+= 1
        let requestID = previewRequestID

        previewError = nil
        previewName = entry?.name

        guard
            let entry,
            !entry.isFolder,
            (isPreviewableImage(name: entry.name) || isPreviewableVideo(name: entry.name)),
            let device = selectedDevice
        else {
            previewImage = nil
            previewPlayer = nil
            previewVideoURL = nil
            cleanupPreviewTempFile()
            return
        }

        previewImage = nil
        let deviceIndex = Int32(device.index)
        let objectID = entry.id
        let ext = URL(fileURLWithPath: entry.name).pathExtension
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("mtp-preview-\(UUID().uuidString).\(ext.isEmpty ? "img" : ext)")

        Task.detached(priority: .userInitiated) {
            var errOut: UnsafeMutablePointer<CChar>?
            let code: Int32 = self.mtpQueue.sync {
                tempURL.path.withCString { path in
                    mtp_download_file(deviceIndex, objectID, path, &errOut)
                }
            }
            let errorMessage: String? = errOut.map { String(cString: $0) }
            if let errOut { mtp_free_string(errOut) }

            await MainActor.run {
                guard requestID == self.previewRequestID else {
                    try? FileManager.default.removeItem(at: tempURL)
                    return
                }
                if code != 0 {
                    self.previewImage = nil
                    self.previewError = errorMessage ?? LocalizationCenter.shared.text("图片预览加载失败", "Failed to load image preview")
                    try? FileManager.default.removeItem(at: tempURL)
                    return
                }

                if self.isPreviewableImage(name: entry.name) {
                    if let image = NSImage(contentsOf: tempURL) {
                        self.cleanupPreviewTempFile()
                        self.previewTempURL = tempURL
                        self.previewPlayer = nil
                        self.previewVideoURL = nil
                        self.previewImage = image
                    } else {
                        self.previewImage = nil
                        self.previewPlayer = nil
                        self.previewVideoURL = nil
                        self.previewError = LocalizationCenter.shared.text("无法解析图片内容", "Unable to parse image data")
                        try? FileManager.default.removeItem(at: tempURL)
                    }
                } else if self.isPreviewableVideo(name: entry.name) {
                    self.cleanupPreviewTempFile()
                    self.previewTempURL = tempURL
                    self.previewImage = nil
                    self.previewVideoURL = tempURL
                    self.previewPlayer = AVPlayer(url: tempURL)
                } else {
                    self.previewImage = nil
                    self.previewPlayer = nil
                    self.previewVideoURL = nil
                    try? FileManager.default.removeItem(at: tempURL)
                }
            }
        }
    }

    private func isPreviewableImage(name: String) -> Bool {
        let ext = URL(fileURLWithPath: name).pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "gif", "bmp", "tiff", "heic", "webp"].contains(ext)
    }

    private func isPreviewableVideo(name: String) -> Bool {
        let ext = URL(fileURLWithPath: name).pathExtension.lowercased()
        return ["mp4", "mov", "m4v", "avi", "mkv", "webm", "3gp"].contains(ext)
    }

    func isImageFileName(_ name: String) -> Bool {
        isPreviewableImage(name: name)
    }

    func isVideoFileName(_ name: String) -> Bool {
        isPreviewableVideo(name: name)
    }

    func isAPKFileName(_ name: String) -> Bool {
        URL(fileURLWithPath: name).pathExtension.lowercased() == "apk"
    }

    func canGenerateThumbnail(for entry: RemoteEntry) -> Bool {
        guard !entry.isFolder else { return false }
        if isPreviewableImage(name: entry.name) { return true }
        if isPreviewableVideo(name: entry.name) {
            return entry.size <= videoThumbnailMaxBytes
        }
        if isAPKFileName(entry.name) {
            return entry.size <= apkThumbnailMaxBytes
        }
        return false
    }

    func requestThumbnailIfNeeded(for entry: RemoteEntry) {
        guard
            canGenerateThumbnail(for: entry),
            thumbnailCache[entry.id] == nil,
            !thumbnailLoading.contains(entry.id),
            let device = selectedDevice
        else { return }

        thumbnailLoading.insert(entry.id)
        let deviceIndex = Int32(device.index)
        let objectID = entry.id
        let isImagePreview = isPreviewableImage(name: entry.name)
        let isVideoPreview = isPreviewableVideo(name: entry.name)
        let isAPK = isAPKFileName(entry.name)
        let ext = URL(fileURLWithPath: entry.name).pathExtension
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("mtp-thumb-\(UUID().uuidString).\(ext.isEmpty ? "img" : ext)")

        DispatchQueue.global(qos: .utility).async {
            var errOut: UnsafeMutablePointer<CChar>?
            let code: Int32 = self.mtpQueue.sync {
                tempURL.path.withCString { path in
                    mtp_download_file(deviceIndex, objectID, path, &errOut)
                }
            }
            if let errOut { mtp_free_string(errOut) }

            let image: NSImage?
            if code == 0 {
                if isImagePreview {
                    image = NSImage(contentsOf: tempURL)
                } else if isVideoPreview {
                    let asset = AVURLAsset(url: tempURL)
                    let generator = AVAssetImageGenerator(asset: asset)
                    generator.appliesPreferredTrackTransform = true
                    let time = CMTime(seconds: 1.0, preferredTimescale: 600)
                    if let cgImage = try? generator.copyCGImage(at: time, actualTime: nil) {
                        image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
                    } else {
                        image = nil
                    }
                } else if isAPK {
                    image = Self.extractAPKIcon(from: tempURL)
                } else {
                    image = nil
                }
            } else {
                image = nil
            }
            try? FileManager.default.removeItem(at: tempURL)

            DispatchQueue.main.async {
                self.thumbnailLoading.remove(entry.id)
                if let image {
                    self.thumbnailCache[entry.id] = image
                }
            }
        }
    }

    nonisolated private static func extractAPKIcon(from apkURL: URL) -> NSImage? {
        let listData =
            runProcess("/usr/bin/zipinfo", ["-1", apkURL.path]) ??
            runProcess("/usr/bin/unzip", ["-Z1", apkURL.path])
        guard let listData, let listText = String(data: listData, encoding: .utf8) else { return nil }

        let entries = listText
            .split(whereSeparator: \.isNewline)
            .map(String.init)

        let candidates = prioritizeAPKIconEntries(entries, maxCount: 120)
        var bestImage: NSImage?
        var bestRank: (score: Int, area: Int, squarePenalty: Double)?
        for entry in candidates {
            guard let iconData = runProcess("/usr/bin/unzip", ["-p", apkURL.path, entry]) else { continue }
            guard let image = NSImage(data: iconData) else { continue }
            let score = iconPriorityScore(entry)
            let size = image.size
            let area = max(1, Int(size.width * size.height))
            let ratio = size.height > 0 ? (size.width / size.height) : 1
            let squarePenalty = abs(Double(ratio - 1.0))
            if let rank = bestRank {
                if score < rank.score ||
                    (score == rank.score && area > rank.area) ||
                    (score == rank.score && area == rank.area && squarePenalty < rank.squarePenalty) {
                    bestRank = (score, area, squarePenalty)
                    bestImage = image
                }
            } else {
                bestRank = (score, area, squarePenalty)
                bestImage = image
            }
        }
        return bestImage
    }

    nonisolated private static func prioritizeAPKIconEntries(_ entries: [String], maxCount: Int) -> [String] {
        return entries
            .map { (path: $0, score: iconPriorityScore($0)) }
            .filter { $0.score < Int.max }
            .sorted { lhs, rhs in
                if lhs.score == rhs.score {
                    return lhs.path.count < rhs.path.count
                }
                return lhs.score < rhs.score
            }
            .prefix(maxCount)
            .map(\.path)
    }

    nonisolated private static func iconPriorityScore(_ path: String) -> Int {
        let lower = path.lowercased()
        guard lower.hasPrefix("res/") else { return Int.max }
        guard lower.hasSuffix(".png") || lower.hasSuffix(".webp") else { return Int.max }

        if lower.contains("/mipmap") && lower.contains("ic_launcher_foreground") { return 0 }
        if lower.contains("/drawable") && lower.contains("ic_launcher_foreground") { return 1 }
        if lower.contains("/mipmap") && lower.contains("ic_launcher") && lower.contains("xxxhdpi") { return 2 }
        if lower.contains("/mipmap") && lower.contains("ic_launcher") && lower.contains("xxhdpi") { return 3 }
        if lower.contains("/mipmap") && lower.contains("ic_launcher") && lower.contains("xhdpi") { return 4 }
        if lower.contains("/mipmap") && lower.contains("ic_launcher") { return 5 }
        if lower.contains("/drawable") && lower.contains("ic_launcher") { return 6 }
        if lower.contains("launcher") { return 7 }
        if lower.contains("app_icon") { return 8 }
        if lower.contains("/mipmap") { return 20 }
        if lower.contains("/drawable") { return 40 }
        return Int.max
    }

    nonisolated private static func runProcess(_ launchPath: String, _ arguments: [String]) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            return pipe.fileHandleForReading.readDataToEndOfFile()
        } catch {
            return nil
        }
    }

    private func cleanupPreviewTempFile() {
        previewPlayer?.pause()
        previewPlayer = nil
        previewVideoURL = nil
        if let previewTempURL {
            try? FileManager.default.removeItem(at: previewTempURL)
            self.previewTempURL = nil
        }
    }

    private func setClipboardEntry(_ entry: ClipboardEntry?) {
        clipboardEntry = entry
        hasClipboardEntry = (entry != nil)
        if let entry {
            switch entry.mode {
            case .copy:
                clipboardPendingText = "\(LocalizationCenter.shared.text("待粘贴（复制）", "Pending paste (copy)")): \(entry.entry.name)"
            case .move:
                clipboardPendingText = "\(LocalizationCenter.shared.text("待粘贴（剪切）", "Pending paste (cut)")): \(entry.entry.name)"
            }
        } else {
            clipboardPendingText = nil
        }
    }

    func dragProvider(for entry: RemoteEntry) -> NSItemProvider {
        if !canDownload(entry) {
            errorMessage = LocalizationCenter.shared.text("以 . 开头的文件禁止下载", "Files starting with '.' cannot be downloaded")
            return NSItemProvider()
        }
        guard let device = selectedDevice else {
            return NSItemProvider()
        }
        let deviceIndex = Int32(device.index)
        let queue = mtpQueue
        typealias ExportResultHandler = @Sendable (Result<URL, Error>) -> Void

        final class ExportCoordinator: @unchecked Sendable {
            private let lock = NSLock()
            private var started = false
            private var result: Result<URL, Error>?
            private var waiters: [ExportResultHandler] = []

            func run(_ work: @escaping @Sendable (@escaping ExportResultHandler) -> Void,
                     completion: @escaping ExportResultHandler) {
                lock.lock()
                if let result {
                    lock.unlock()
                    completion(result)
                    return
                }
                waiters.append(completion)
                let shouldStart = !started
                if shouldStart { started = true }
                lock.unlock()
                guard shouldStart else { return }

                work { [weak self] result in
                    guard let self else { return }
                    self.lock.lock()
                    self.result = result
                    let callbacks = self.waiters
                    self.waiters.removeAll()
                    self.lock.unlock()
                    callbacks.forEach { $0(result) }
                }
            }
        }
        let coordinator = ExportCoordinator()

        let provider = NSItemProvider()
        provider.suggestedName = entry.name
        let exportItem: @Sendable (@escaping ExportResultHandler) -> Void = { completion in
            coordinator.run({ finish in
                DispatchQueue.global(qos: .userInitiated).async {
                    var shouldShowProgress = false
                    do {
                        func listEntries(storageID: UInt32, parentID: UInt32) throws -> [RemoteEntry] {
                            var jsonOut: UnsafeMutablePointer<CChar>?
                            var errOut: UnsafeMutablePointer<CChar>?
                            let code: Int32 = queue.sync {
                                mtp_list_entries(deviceIndex, storageID, parentID, &jsonOut, &errOut)
                            }
                            defer {
                                if let jsonOut { mtp_free_string(jsonOut) }
                                if let errOut { mtp_free_string(errOut) }
                            }
                            if code != 0 {
                                let message = errOut.map { String(cString: $0) } ?? LocalizationCenter.shared.text("读取目录失败", "Failed to read directory")
                                throw NSError(domain: "MTP", code: Int(code), userInfo: [NSLocalizedDescriptionKey: message])
                            }
                            guard let jsonOut else { return [] }
                            return try JSONDecoder().decode([RemoteEntry].self, from: Data(String(cString: jsonOut).utf8))
                        }

                        func stats(for node: RemoteEntry) throws -> (bytes: UInt64, files: Int) {
                            if !node.isFolder {
                                return (max(UInt64(1), node.size), 1)
                            }
                            let children = try listEntries(storageID: node.storageId, parentID: node.id)
                            var totalBytes: UInt64 = 0
                            var totalFiles = 0
                            for child in children {
                                let childStats = try stats(for: child)
                                totalBytes += childStats.bytes
                                totalFiles += childStats.files
                            }
                            if totalFiles == 0 {
                                return (1, 1)
                            }
                            return (totalBytes, totalFiles)
                        }

                        func downloadObject(file: RemoteEntry, destination: URL, doneBytes: inout UInt64, doneFiles: inout Int, totalFiles: Int) throws {
                            if shouldShowProgress {
                                mtp_download_progress_set_downloaded(doneBytes)
                            }
                            var errOut: UnsafeMutablePointer<CChar>?
                            let code: Int32 = queue.sync {
                                destination.path.withCString { path in
                                    mtp_download_file(deviceIndex, file.id, path, &errOut)
                                }
                            }
                            defer {
                                if let errOut { mtp_free_string(errOut) }
                            }
                            if code != 0 {
                                let message = errOut.map { String(cString: $0) } ?? LocalizationCenter.shared.text("下载失败", "Download failed")
                                throw NSError(domain: "MTP", code: Int(code), userInfo: [NSLocalizedDescriptionKey: message])
                            }
                            doneBytes += max(UInt64(1), file.size)
                            doneFiles += 1
                            if shouldShowProgress {
                                mtp_download_progress_set_downloaded(doneBytes)
                                let progressFiles = doneFiles
                                Task { @MainActor [weak self] in
                                    self?.downloadProgressText = "\(LocalizationCenter.shared.text("下载中", "Downloading")) \(progressFiles)/\(max(1, totalFiles))"
                                }
                            }
                        }

                        func exportFolder(folder: RemoteEntry, destination: URL, doneBytes: inout UInt64, doneFiles: inout Int, totalFiles: Int) throws {
                            let children = try listEntries(storageID: folder.storageId, parentID: folder.id)
                            for child in children {
                                let childURL = destination.appendingPathComponent(child.name, isDirectory: child.isFolder)
                                if child.isFolder {
                                    try FileManager.default.createDirectory(at: childURL, withIntermediateDirectories: true)
                                    try exportFolder(folder: child, destination: childURL, doneBytes: &doneBytes, doneFiles: &doneFiles, totalFiles: totalFiles)
                                } else {
                                    try downloadObject(file: child, destination: childURL, doneBytes: &doneBytes, doneFiles: &doneFiles, totalFiles: totalFiles)
                                }
                            }
                        }

                        let exportStats = try stats(for: entry)
                        let totalBytes = max(UInt64(1), exportStats.bytes)
                        shouldShowProgress = totalBytes >= self.progressDisplayThresholdBytes
                        if shouldShowProgress {
                            Task { @MainActor [weak self] in
                                guard let self else { return }
                                self.beginDownloadProgress(totalBytes: totalBytes, blocking: true)
                            }
                        }

                        let baseDir = FileManager.default.temporaryDirectory
                            .appendingPathComponent("mtp-drag-\(UUID().uuidString)", isDirectory: true)
                        try FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
                        let exportURL = baseDir.appendingPathComponent(entry.name, isDirectory: entry.isFolder)
                        var doneBytes: UInt64 = 0
                        var doneFiles = 0
                        if entry.isFolder {
                            try FileManager.default.createDirectory(at: exportURL, withIntermediateDirectories: true)
                            try exportFolder(folder: entry, destination: exportURL, doneBytes: &doneBytes, doneFiles: &doneFiles, totalFiles: exportStats.files)
                        } else {
                            try downloadObject(file: entry, destination: exportURL, doneBytes: &doneBytes, doneFiles: &doneFiles, totalFiles: exportStats.files)
                        }
                        if shouldShowProgress {
                            Task { @MainActor [weak self] in
                                self?.endDownloadProgress(success: true)
                            }
                        }
                        finish(.success(exportURL))
                    } catch {
                        if shouldShowProgress {
                            Task { @MainActor [weak self] in
                                self?.endDownloadProgress(success: false)
                            }
                        }
                        finish(.failure(error))
                    }
                }
            }, completion: completion)
        }
        let register: (String, Bool) -> Void = { typeIdentifier, inPlace in
            provider.registerFileRepresentation(forTypeIdentifier: typeIdentifier, fileOptions: [], visibility: .all) { completion in
                exportItem { result in
                    switch result {
                    case .success(let exportURL):
                        completion(exportURL, inPlace, nil)
                    case .failure(let error):
                        DispatchQueue.main.async {
                            self.errorMessage = error.localizedDescription
                        }
                        completion(nil, inPlace, error)
                    }
                }
                return nil
            }
        }
        if entry.isFolder {
            register(UTType.item.identifier, false)
            register(UTType.folder.identifier, false)
        } else {
            register(UTType.item.identifier, false)
            register(UTType.data.identifier, false)
        }
        return provider
    }

    private func callJSON(_ call: (_ jsonOut: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>,
                                    _ errOut: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> Int32) throws -> String {
        var jsonOut: UnsafeMutablePointer<CChar>?
        var errOut: UnsafeMutablePointer<CChar>?

        defer {
            if let jsonOut { mtp_free_string(jsonOut) }
            if let errOut { mtp_free_string(errOut) }
        }

        let code: Int32 = mtpQueue.sync {
            call(&jsonOut, &errOut)
        }
        if code != 0 {
            let message = errOut.map { String(cString: $0) } ?? LocalizationCenter.shared.text("未知错误", "Unknown error")
            throw NSError(domain: "MTP", code: Int(code), userInfo: [NSLocalizedDescriptionKey: message])
        }

        guard let jsonOut else {
            throw NSError(domain: "MTP", code: -1, userInfo: [NSLocalizedDescriptionKey: LocalizationCenter.shared.text("返回数据为空", "Empty response data")])
        }
        return String(cString: jsonOut)
    }

    private func callNoResult(_ call: (_ errOut: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> Int32) throws {
        var errOut: UnsafeMutablePointer<CChar>?
        defer {
            if let errOut { mtp_free_string(errOut) }
        }

        let code: Int32 = mtpQueue.sync {
            call(&errOut)
        }
        if code != 0 {
            let message = errOut.map { String(cString: $0) } ?? LocalizationCenter.shared.text("未知错误", "Unknown error")
            throw NSError(domain: "MTP", code: Int(code), userInfo: [NSLocalizedDescriptionKey: message])
        }
    }

    private func callUInt32(_ call: (_ valueOut: UnsafeMutablePointer<UInt32>,
                                      _ errOut: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> Int32) throws -> UInt32 {
        var valueOut: UInt32 = 0
        var errOut: UnsafeMutablePointer<CChar>?
        defer {
            if let errOut { mtp_free_string(errOut) }
        }

        let code: Int32 = mtpQueue.sync {
            call(&valueOut, &errOut)
        }
        if code != 0 {
            let message = errOut.map { String(cString: $0) } ?? LocalizationCenter.shared.text("未知错误", "Unknown error")
            throw NSError(domain: "MTP", code: Int(code), userInfo: [NSLocalizedDescriptionKey: message])
        }
        return valueOut
    }
}
