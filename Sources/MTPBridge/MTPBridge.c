#include "include/MTPBridge.h"

#include "../../Vendor/libmtp/include/libmtp.h"
#include <stdarg.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

typedef struct libusb_context libusb_context;
typedef struct libusb_device libusb_device;
typedef struct libusb_device_handle libusb_device_handle;

int libusb_init(libusb_context **ctx);
void libusb_exit(libusb_context *ctx);
ssize_t libusb_get_device_list(libusb_context *ctx, libusb_device ***list);
void libusb_free_device_list(libusb_device **list, int unref_devices);
uint8_t libusb_get_bus_number(libusb_device *dev);
uint8_t libusb_get_device_address(libusb_device *dev);
int libusb_get_device_speed(libusb_device *dev);
int libusb_open(libusb_device *dev, libusb_device_handle **dev_handle);
void libusb_close(libusb_device_handle *dev_handle);
int libusb_reset_device(libusb_device_handle *dev_handle);

enum {
    LIBUSB_SPEED_UNKNOWN = 0,
    LIBUSB_SPEED_LOW = 1,
    LIBUSB_SPEED_FULL = 2,
    LIBUSB_SPEED_HIGH = 3,
    LIBUSB_SPEED_SUPER = 4,
    LIBUSB_SPEED_SUPER_PLUS = 5,
    LIBUSB_SPEED_SUPER_PLUS_X2 = 6
};

static char *dup_cstr(const char *value) {
    if (!value) {
        return NULL;
    }
    size_t len = strlen(value);
    char *result = malloc(len + 1);
    if (!result) {
        return NULL;
    }
    memcpy(result, value, len + 1);
    return result;
}

static void set_error(char **error_out, const char *format, ...) {
    if (!error_out) {
        return;
    }
    char buffer[512];
    va_list args;
    va_start(args, format);
    vsnprintf(buffer, sizeof(buffer), format, args);
    va_end(args);
    *error_out = dup_cstr(buffer);
}

typedef struct {
    char *data;
    size_t len;
    size_t cap;
} string_builder;

static LIBMTP_mtpdevice_t *g_cached_device = NULL;
static int g_cached_device_index = -1;
static atomic_ullong g_upload_total = 0;
static atomic_ullong g_upload_uploaded = 0;
static atomic_ullong g_upload_base = 0;
static atomic_int g_upload_active = 0;
static atomic_int g_upload_cancel_requested = 0;
static atomic_ullong g_download_total = 0;
static atomic_ullong g_download_uploaded = 0;
static atomic_ullong g_download_base = 0;
static atomic_int g_download_active = 0;
static atomic_int g_download_cancel_requested = 0;

static void close_device(LIBMTP_mtpdevice_t *device);
static void invalidate_cached_device(void);

static int upload_progress_callback(uint64_t const sent, uint64_t const total, void const * const data) {
    (void)total;
    (void)data;
    uint64_t base = atomic_load(&g_upload_base);
    uint64_t overall_total = atomic_load(&g_upload_total);
    uint64_t overall_uploaded = base + sent;
    if (overall_total > 0 && overall_uploaded > overall_total) {
        overall_uploaded = overall_total;
    }
    atomic_store(&g_upload_uploaded, overall_uploaded);
    return 0;
}

static const char *usb_speed_text_for_raw_device(const LIBMTP_raw_device_t *raw_device) {
    if (!raw_device) {
        return "未知";
    }

    libusb_context *ctx = NULL;
    libusb_device **devices = NULL;
    ssize_t count = 0;
    const char *result = "未知";

    if (libusb_init(&ctx) != 0) {
        return result;
    }

    count = libusb_get_device_list(ctx, &devices);
    if (count < 0 || !devices) {
        libusb_exit(ctx);
        return result;
    }

    for (ssize_t i = 0; i < count; i++) {
        libusb_device *dev = devices[i];
        if (!dev) {
            continue;
        }
        uint8_t bus = libusb_get_bus_number(dev);
        uint8_t addr = libusb_get_device_address(dev);
        if ((uint32_t)bus == raw_device->bus_location && addr == raw_device->devnum) {
            int speed = libusb_get_device_speed(dev);
            switch (speed) {
                case LIBUSB_SPEED_LOW:
                    result = "USB 1.1 (Low-Speed)";
                    break;
                case LIBUSB_SPEED_FULL:
                    result = "USB 1.1 (Full-Speed)";
                    break;
                case LIBUSB_SPEED_HIGH:
                    result = "USB 2.0 (High-Speed)";
                    break;
                case LIBUSB_SPEED_SUPER:
                    result = "USB 3.x (SuperSpeed)";
                    break;
                case LIBUSB_SPEED_SUPER_PLUS:
                case LIBUSB_SPEED_SUPER_PLUS_X2:
                    result = "USB 3.x (SuperSpeed+)";
                    break;
                default:
                    result = "未知";
                    break;
            }
            break;
        }
    }

    libusb_free_device_list(devices, 1);
    libusb_exit(ctx);
    return result;
}

static int download_progress_callback(uint64_t const sent, uint64_t const total, void const * const data) {
    (void)total;
    (void)data;
    uint64_t base = atomic_load(&g_download_base);
    uint64_t overall_total = atomic_load(&g_download_total);
    uint64_t overall_downloaded = base + sent;
    if (overall_total > 0 && overall_downloaded > overall_total) {
        overall_downloaded = overall_total;
    }
    atomic_store(&g_download_uploaded, overall_downloaded);
    return 0;
}

static bool sb_init(string_builder *sb, size_t initial) {
    sb->data = malloc(initial);
    if (!sb->data) {
        return false;
    }
    sb->len = 0;
    sb->cap = initial;
    sb->data[0] = '\0';
    return true;
}

static bool sb_ensure(string_builder *sb, size_t extra) {
    if (sb->len + extra + 1 <= sb->cap) {
        return true;
    }
    size_t next = sb->cap;
    while (sb->len + extra + 1 > next) {
        next *= 2;
    }
    char *expanded = realloc(sb->data, next);
    if (!expanded) {
        return false;
    }
    sb->data = expanded;
    sb->cap = next;
    return true;
}

static bool sb_append_raw(string_builder *sb, const char *value) {
    size_t n = strlen(value);
    if (!sb_ensure(sb, n)) {
        return false;
    }
    memcpy(sb->data + sb->len, value, n);
    sb->len += n;
    sb->data[sb->len] = '\0';
    return true;
}

static bool sb_append_fmt(string_builder *sb, const char *format, ...) {
    char temp[1024];
    va_list args;
    va_start(args, format);
    int written = vsnprintf(temp, sizeof(temp), format, args);
    va_end(args);
    if (written < 0) {
        return false;
    }
    if ((size_t)written >= sizeof(temp)) {
        return false;
    }
    return sb_append_raw(sb, temp);
}

static bool sb_append_json_string(string_builder *sb, const char *value) {
    if (!sb_append_raw(sb, "\"")) {
        return false;
    }
    if (value) {
        for (const unsigned char *p = (const unsigned char *)value; *p; p++) {
            switch (*p) {
                case '\\':
                    if (!sb_append_raw(sb, "\\\\")) return false;
                    break;
                case '"':
                    if (!sb_append_raw(sb, "\\\"")) return false;
                    break;
                case '\n':
                    if (!sb_append_raw(sb, "\\n")) return false;
                    break;
                case '\r':
                    if (!sb_append_raw(sb, "\\r")) return false;
                    break;
                case '\t':
                    if (!sb_append_raw(sb, "\\t")) return false;
                    break;
                default:
                    if (*p < 0x20) {
                        if (!sb_append_fmt(sb, "\\u%04x", *p)) return false;
                    } else {
                        char c[2] = {(char)*p, '\0'};
                        if (!sb_append_raw(sb, c)) return false;
                    }
            }
        }
    }
    return sb_append_raw(sb, "\"");
}

static bool sb_append_entry_json(string_builder *sb, const LIBMTP_file_t *file, const char *prefix) {
    int is_folder = file->filetype == LIBMTP_FILETYPE_FOLDER;
    const char *type_text = is_folder ? "Folder" : LIBMTP_Get_Filetype_Description(file->filetype);
    if (!type_text || type_text[0] == '\0') {
        type_text = "Unknown";
    }
    return sb_append_fmt(sb,
                         "%s{\"id\":%u,\"parentId\":%u,\"storageId\":%u,\"name\":",
                         prefix,
                         file->item_id,
                         file->parent_id,
                         file->storage_id) &&
           sb_append_json_string(sb, file->filename ? file->filename : "") &&
           sb_append_raw(sb, ",\"fileType\":") &&
           sb_append_json_string(sb, type_text) &&
           sb_append_fmt(sb,
                         ",\"modifiedAt\":%llu,\"size\":%llu,\"isFolder\":%s}",
                         (unsigned long long)file->modificationdate,
                         (unsigned long long)file->filesize,
                         is_folder ? "true" : "false");
}

static char *mtp_error_stack_text(LIBMTP_mtpdevice_t *device) {
    LIBMTP_error_t *stack = LIBMTP_Get_Errorstack(device);
    if (!stack) {
        return dup_cstr("");
    }
    string_builder sb;
    if (!sb_init(&sb, 512)) {
        return dup_cstr("");
    }
    int idx = 0;
    for (LIBMTP_error_t *e = stack; e != NULL; e = e->next) {
        const char *text = e->error_text ? e->error_text : "unknown";
        if (!sb_append_fmt(&sb, "%s[%d] code=%d %s", idx == 0 ? "" : " | ", idx, (int)e->errornumber, text)) {
            free(sb.data);
            return dup_cstr("");
        }
        idx++;
    }
    return sb.data;
}

static int open_device_by_index(int device_index, LIBMTP_mtpdevice_t **out_device, char **error_out) {
    if (g_cached_device && g_cached_device_index == device_index) {
        if (LIBMTP_Get_Storage(g_cached_device, LIBMTP_STORAGE_SORTBY_NOTSORTED) != 0) {
            invalidate_cached_device();
        } else {
            *out_device = g_cached_device;
            return 0;
        }
    }

    if (g_cached_device && g_cached_device_index != device_index) {
        invalidate_cached_device();
    }

    LIBMTP_raw_device_t *raw_devices = NULL;
    int raw_count = 0;

    LIBMTP_Init();
    int detect_status = LIBMTP_Detect_Raw_Devices(&raw_devices, &raw_count);
    if (detect_status != 0 || raw_count <= 0) {
        set_error(error_out, "未检测到 MTP 设备，请确认手机已解锁并启用文件传输模式。");
        free(raw_devices);
        return -1;
    }

    if (device_index < 0 || device_index >= raw_count) {
        set_error(error_out, "设备索引越界：%d", device_index);
        free(raw_devices);
        return -1;
    }

    LIBMTP_mtpdevice_t *device = LIBMTP_Open_Raw_Device_Uncached(&raw_devices[device_index]);
    free(raw_devices);

    if (!device) {
        set_error(error_out, "打开 MTP 设备失败。请检查 USB 连接。");
        return -1;
    }

    if (LIBMTP_Get_Storage(device, LIBMTP_STORAGE_SORTBY_NOTSORTED) != 0) {
        set_error(error_out, "读取设备存储信息失败。");
        close_device(device);
        return -1;
    }

    g_cached_device = device;
    g_cached_device_index = device_index;
    *out_device = device;
    return 0;
}

static void close_device(LIBMTP_mtpdevice_t *device) {
    if (device == g_cached_device) {
        return;
    }
    if (device) {
        LIBMTP_Release_Device(device);
    }
}

static void invalidate_cached_device(void) {
    if (g_cached_device) {
        LIBMTP_Release_Device(g_cached_device);
        g_cached_device = NULL;
        g_cached_device_index = -1;
    }
}

void mtp_reset_session(void) {
    invalidate_cached_device();
}

int mtp_eject_device(int device_index, char **error_out) {
    invalidate_cached_device();

    LIBMTP_raw_device_t *raw_devices = NULL;
    int raw_count = 0;
    int detect_status = LIBMTP_Detect_Raw_Devices(&raw_devices, &raw_count);
    if (detect_status != LIBMTP_ERROR_NONE || !raw_devices || raw_count <= 0) {
        free(raw_devices);
        set_error(error_out, "未检测到可弹出的 MTP 设备");
        return -1;
    }
    if (device_index < 0 || device_index >= raw_count) {
        free(raw_devices);
        set_error(error_out, "设备索引越界：%d", device_index);
        return -2;
    }

    uint32_t target_bus = raw_devices[device_index].bus_location;
    uint8_t target_addr = raw_devices[device_index].devnum;
    free(raw_devices);

    libusb_context *ctx = NULL;
    if (libusb_init(&ctx) != 0 || !ctx) {
        set_error(error_out, "初始化 libusb 失败");
        return -3;
    }

    libusb_device **devices = NULL;
    ssize_t count = libusb_get_device_list(ctx, &devices);
    if (count < 0 || !devices) {
        libusb_exit(ctx);
        set_error(error_out, "获取 USB 设备列表失败");
        return -4;
    }

    int result = -5;
    for (ssize_t i = 0; i < count; i++) {
        libusb_device *dev = devices[i];
        if (!dev) continue;
        uint8_t bus = libusb_get_bus_number(dev);
        uint8_t addr = libusb_get_device_address(dev);
        if ((uint32_t)bus != target_bus || addr != target_addr) continue;

        libusb_device_handle *handle = NULL;
        if (libusb_open(dev, &handle) != 0 || !handle) {
            set_error(error_out, "打开 USB 设备失败，无法弹出");
            result = -6;
            break;
        }

        int rc = libusb_reset_device(handle);
        libusb_close(handle);
        if (rc != 0) {
            set_error(error_out, "重置 USB 设备失败（%d）", rc);
            result = -7;
        } else {
            result = 0;
        }
        break;
    }

    if (result == -5) {
        set_error(error_out, "未找到目标 USB 设备");
    }

    libusb_free_device_list(devices, 1);
    libusb_exit(ctx);
    return result;
}

void mtp_upload_progress_begin(uint64_t total_bytes) {
    atomic_store(&g_upload_total, total_bytes);
    atomic_store(&g_upload_uploaded, 0);
    atomic_store(&g_upload_base, 0);
    atomic_store(&g_upload_active, 1);
    atomic_store(&g_upload_cancel_requested, 0);
}

void mtp_upload_progress_set_uploaded(uint64_t uploaded_bytes) {
    atomic_store(&g_upload_base, uploaded_bytes);
    atomic_store(&g_upload_uploaded, uploaded_bytes);
}

void mtp_upload_progress_end(void) {
    atomic_store(&g_upload_active, 0);
}

int mtp_upload_progress_get(uint64_t *uploaded_out, uint64_t *total_out, int *active_out) {
    if (uploaded_out) {
        *uploaded_out = atomic_load(&g_upload_uploaded);
    }
    if (total_out) {
        *total_out = atomic_load(&g_upload_total);
    }
    if (active_out) {
        *active_out = atomic_load(&g_upload_active);
    }
    return 0;
}

void mtp_upload_cancel_request(void) {
    atomic_store(&g_upload_cancel_requested, 1);
}

int mtp_upload_cancel_requested(void) {
    return atomic_load(&g_upload_cancel_requested);
}

void mtp_download_progress_begin(uint64_t total_bytes) {
    atomic_store(&g_download_total, total_bytes);
    atomic_store(&g_download_uploaded, 0);
    atomic_store(&g_download_base, 0);
    atomic_store(&g_download_active, 1);
    atomic_store(&g_download_cancel_requested, 0);
}

void mtp_download_progress_set_downloaded(uint64_t downloaded_bytes) {
    atomic_store(&g_download_base, downloaded_bytes);
    atomic_store(&g_download_uploaded, downloaded_bytes);
}

void mtp_download_progress_end(void) {
    atomic_store(&g_download_active, 0);
}

int mtp_download_progress_get(uint64_t *downloaded_out, uint64_t *total_out, int *active_out) {
    if (downloaded_out) {
        *downloaded_out = atomic_load(&g_download_uploaded);
    }
    if (total_out) {
        *total_out = atomic_load(&g_download_total);
    }
    if (active_out) {
        *active_out = atomic_load(&g_download_active);
    }
    return 0;
}

void mtp_download_cancel_request(void) {
    atomic_store(&g_download_cancel_requested, 1);
}

int mtp_download_cancel_requested(void) {
    return atomic_load(&g_download_cancel_requested);
}

int mtp_list_devices(char **json_out, char **error_out) {
    if (json_out) {
        *json_out = NULL;
    }
    if (error_out) {
        *error_out = NULL;
    }

    LIBMTP_raw_device_t *raw_devices = NULL;
    int raw_count = 0;

    LIBMTP_Init();
    int detect_status = LIBMTP_Detect_Raw_Devices(&raw_devices, &raw_count);
    if (detect_status == LIBMTP_ERROR_NO_DEVICE_ATTACHED || raw_count == 0) {
        if (json_out) {
            *json_out = dup_cstr("[]");
        }
        free(raw_devices);
        return 0;
    }
    if (detect_status != 0 || raw_count < 0) {
        set_error(error_out, "扫描 MTP 设备失败。请确认 libmtp 安装正确。\n");
        free(raw_devices);
        return -1;
    }

    string_builder sb;
    if (!sb_init(&sb, 2048)) {
        free(raw_devices);
        set_error(error_out, "内存不足。");
        return -1;
    }

    if (!sb_append_raw(&sb, "[")) {
        free(raw_devices);
        free(sb.data);
        set_error(error_out, "内存不足。");
        return -1;
    }

    int device_count = 0;
    for (int i = 0; i < raw_count; i++) {
        LIBMTP_mtpdevice_t *device = LIBMTP_Open_Raw_Device_Uncached(&raw_devices[i]);
        char *friendly = NULL;
        if (device) {
            friendly = LIBMTP_Get_Friendlyname(device);
            if (!friendly || friendly[0] == '\0') {
                if (friendly) {
                    free(friendly);
                    friendly = NULL;
                }
                char *vendor = LIBMTP_Get_Manufacturername(device);
                char *model = LIBMTP_Get_Modelname(device);
                const char *vendor_text = vendor ? vendor : "";
                const char *model_text = model ? model : "";
                if (vendor_text[0] != '\0' && model_text[0] != '\0') {
                    size_t len = strlen(vendor_text) + strlen(model_text) + 2;
                    friendly = malloc(len);
                    if (friendly) {
                        snprintf(friendly, len, "%s %s", vendor_text, model_text);
                    }
                } else if (model_text[0] != '\0') {
                    friendly = dup_cstr(model_text);
                } else {
                    friendly = dup_cstr("Android Device");
                }
                if (vendor) free(vendor);
                if (model) free(model);
            }
        } else {
            const char *vendor_text = raw_devices[i].device_entry.vendor ? raw_devices[i].device_entry.vendor : "";
            const char *product_text = raw_devices[i].device_entry.product ? raw_devices[i].device_entry.product : "";
            if (vendor_text[0] != '\0' && product_text[0] != '\0') {
                size_t len = strlen(vendor_text) + strlen(product_text) + 2;
                friendly = malloc(len);
                if (friendly) {
                    snprintf(friendly, len, "%s %s", vendor_text, product_text);
                }
            } else if (product_text[0] != '\0') {
                friendly = dup_cstr(product_text);
            } else {
                friendly = dup_cstr("Android Device");
            }
        }
        if (!friendly) {
            friendly = dup_cstr("Android Device");
        }

        const char *usb_speed = usb_speed_text_for_raw_device(&raw_devices[i]);

        if (!sb_append_fmt(&sb, "%s{\"index\":%d,\"name\":", device_count == 0 ? "" : ",", i) ||
            !sb_append_json_string(&sb, friendly) ||
            !sb_append_raw(&sb, ",\"usbSpeed\":") ||
            !sb_append_json_string(&sb, usb_speed) ||
            !sb_append_raw(&sb, ",\"storages\":[")) {
            free(friendly);
            close_device(device);
            free(raw_devices);
            free(sb.data);
            set_error(error_out, "序列化设备信息失败。");
            return -1;
        }

        if (device && LIBMTP_Get_Storage(device, LIBMTP_STORAGE_SORTBY_NOTSORTED) == 0) {
            LIBMTP_devicestorage_t *storage = device->storage;
            int s = 0;
            while (storage) {
                if (!sb_append_fmt(&sb,
                                   "%s{\"id\":%u,\"description\":",
                                   s == 0 ? "" : ",",
                                   storage->id) ||
                    !sb_append_json_string(&sb, storage->StorageDescription ? storage->StorageDescription : "Storage") ||
                    !sb_append_fmt(&sb,
                                   ",\"freeSpace\":%llu,\"maxCapacity\":%llu}",
                                   (unsigned long long)storage->FreeSpaceInBytes,
                                   (unsigned long long)storage->MaxCapacity)) {
                    free(friendly);
                    close_device(device);
                    free(raw_devices);
                    free(sb.data);
                    set_error(error_out, "序列化存储信息失败。");
                    return -1;
                }
                storage = storage->next;
                s++;
            }
        }

        if (!sb_append_raw(&sb, "]}")) {
            free(friendly);
            close_device(device);
            free(raw_devices);
            free(sb.data);
            set_error(error_out, "序列化设备信息失败。");
            return -1;
        }

        free(friendly);
        close_device(device);
        device_count++;
    }

    free(raw_devices);

    if (!sb_append_raw(&sb, "]")) {
        free(sb.data);
        set_error(error_out, "序列化结果失败。");
        return -1;
    }

    *json_out = sb.data;
    return 0;
}

int mtp_list_entries(int device_index, uint32_t storage_id, uint32_t parent_id, char **json_out, char **error_out) {
    if (json_out) {
        *json_out = NULL;
    }
    if (error_out) {
        *error_out = NULL;
    }

    LIBMTP_mtpdevice_t *device = NULL;
    if (open_device_by_index(device_index, &device, error_out) != 0) {
        return -1;
    }

    LIBMTP_file_t *files = LIBMTP_Get_Files_And_Folders(device, storage_id, parent_id);
    if (!files) {
        uint32_t *children = NULL;
        int child_count = LIBMTP_Get_Children(device, storage_id, parent_id, &children);
        if (child_count >= 0) {
            string_builder sb;
            if (!sb_init(&sb, 4096) || !sb_append_raw(&sb, "[")) {
                if (children) free(children);
                close_device(device);
                set_error(error_out, "内存不足。");
                return -1;
            }

            int written = 0;
            for (int i = 0; i < child_count; i++) {
                LIBMTP_file_t *meta = LIBMTP_Get_Filemetadata(device, children[i]);
                if (!meta) {
                    continue;
                }
                if (!sb_append_entry_json(&sb, meta, written == 0 ? "" : ",")) {
                    LIBMTP_destroy_file_t(meta);
                    if (children) free(children);
                    close_device(device);
                    free(sb.data);
                    set_error(error_out, "序列化文件列表失败。");
                    return -1;
                }
                LIBMTP_destroy_file_t(meta);
                written++;
            }
            if (children) free(children);
            if (!sb_append_raw(&sb, "]")) {
                close_device(device);
                free(sb.data);
                set_error(error_out, "序列化文件列表失败。");
                return -1;
            }
            *json_out = sb.data;
            LIBMTP_Clear_Errorstack(device);
            close_device(device);
            return 0;
        }

        LIBMTP_Clear_Errorstack(device);

        // Final fallback for ROMs that fail GetObjectHandles(parent):
        // load whole file list then filter by parent + storage.
        LIBMTP_file_t *all_files = LIBMTP_Get_Filelisting_With_Callback(device, NULL, NULL);
        if (all_files) {
            string_builder sb;
            if (!sb_init(&sb, 4096) || !sb_append_raw(&sb, "[")) {
                LIBMTP_destroy_file_t(all_files);
                close_device(device);
                set_error(error_out, "内存不足。");
                return -1;
            }

            int written = 0;
            int pass = 0;
            while (pass < 2 && written == 0) {
                for (LIBMTP_file_t *cursor = all_files; cursor != NULL; cursor = cursor->next) {
                    if (cursor->parent_id != parent_id) {
                        continue;
                    }
                    if (pass == 0 && cursor->storage_id != storage_id) {
                        continue;
                    }
                    if (!sb_append_entry_json(&sb, cursor, written == 0 ? "" : ",")) {
                        LIBMTP_destroy_file_t(all_files);
                        close_device(device);
                        free(sb.data);
                        set_error(error_out, "序列化文件列表失败。");
                        return -1;
                    }
                    written++;
                }
                pass++;
            }

            LIBMTP_destroy_file_t(all_files);
            if (!sb_append_raw(&sb, "]")) {
                close_device(device);
                free(sb.data);
                set_error(error_out, "序列化文件列表失败。");
                return -1;
            }
            *json_out = sb.data;
            close_device(device);
            return 0;
        }

        char *stack_text = mtp_error_stack_text(device);
        set_error(error_out,
                  "读取目录失败。storage=%u parent=%u。libmtp=%s",
                  storage_id,
                  parent_id,
                  stack_text ? stack_text : "");
        if (stack_text) free(stack_text);
        LIBMTP_Clear_Errorstack(device);
        close_device(device);
        return -1;
    }

    string_builder sb;
    if (!sb_init(&sb, 4096) || !sb_append_raw(&sb, "[")) {
        LIBMTP_destroy_file_t(files);
        close_device(device);
        set_error(error_out, "内存不足。");
        return -1;
    }

    int i = 0;
    for (LIBMTP_file_t *cursor = files; cursor != NULL; cursor = cursor->next) {
        if (!sb_append_entry_json(&sb, cursor, i == 0 ? "" : ",")) {
            LIBMTP_destroy_file_t(files);
            close_device(device);
            free(sb.data);
            set_error(error_out, "序列化文件列表失败。");
            return -1;
        }
        i++;
    }

    if (!sb_append_raw(&sb, "]")) {
        LIBMTP_destroy_file_t(files);
        close_device(device);
        free(sb.data);
        set_error(error_out, "序列化文件列表失败。");
        return -1;
    }

    LIBMTP_destroy_file_t(files);
    close_device(device);

    *json_out = sb.data;
    return 0;
}

int mtp_download_file(int device_index, uint32_t object_id, const char *local_path, char **error_out) {
    if (error_out) {
        *error_out = NULL;
    }

    LIBMTP_mtpdevice_t *device = NULL;
    if (open_device_by_index(device_index, &device, error_out) != 0) {
        return -1;
    }

    int ret = LIBMTP_Get_File_To_File(device, object_id, local_path, download_progress_callback, NULL);
    close_device(device);
    if (ret != 0) {
        if (atomic_load(&g_download_cancel_requested) != 0) {
            set_error(error_out, "下载已取消");
            return -2;
        }
        set_error(error_out, "下载失败：%s", local_path);
        return -1;
    }
    return 0;
}

int mtp_upload_file_with_id(int device_index, uint32_t storage_id, uint32_t parent_id, const char *local_path, const char *remote_name, uint32_t *new_object_id_out, char **error_out) {
    if (error_out) {
        *error_out = NULL;
    }
    if (new_object_id_out) {
        *new_object_id_out = 0;
    }

    struct stat st;
    if (stat(local_path, &st) != 0) {
        set_error(error_out, "本地文件不存在：%s", local_path);
        return -1;
    }

    LIBMTP_mtpdevice_t *device = NULL;
    if (open_device_by_index(device_index, &device, error_out) != 0) {
        return -1;
    }

    LIBMTP_file_t *file = LIBMTP_new_file_t();
    if (!file) {
        close_device(device);
        set_error(error_out, "创建文件元数据失败。\n");
        return -1;
    }

    file->filename = dup_cstr(remote_name);
    file->filesize = (uint64_t)st.st_size;
    file->parent_id = parent_id;
    file->storage_id = storage_id;
    file->filetype = LIBMTP_FILETYPE_UNKNOWN;

    int ret = LIBMTP_Send_File_From_File(device, local_path, file, upload_progress_callback, NULL);
    if (ret == 0 && new_object_id_out) {
        *new_object_id_out = file->item_id;
    }

    LIBMTP_destroy_file_t(file);
    close_device(device);

    if (ret != 0) {
        if (atomic_load(&g_upload_cancel_requested) != 0) {
            set_error(error_out, "上传已取消");
            return -2;
        }
        set_error(error_out, "上传失败：%s", local_path);
        return -1;
    }
    return 0;
}

int mtp_upload_file(int device_index, uint32_t storage_id, uint32_t parent_id, const char *local_path, const char *remote_name, char **error_out) {
    return mtp_upload_file_with_id(device_index, storage_id, parent_id, local_path, remote_name, NULL, error_out);
}

int mtp_create_folder(int device_index, uint32_t storage_id, uint32_t parent_id, const char *folder_name, uint32_t *new_folder_id_out, char **error_out) {
    if (error_out) {
        *error_out = NULL;
    }
    if (new_folder_id_out) {
        *new_folder_id_out = 0;
    }

    LIBMTP_mtpdevice_t *device = NULL;
    if (open_device_by_index(device_index, &device, error_out) != 0) {
        return -1;
    }

    uint32_t folder_id = LIBMTP_Create_Folder(device, (char *)folder_name, parent_id, storage_id);
    close_device(device);

    if (folder_id == 0) {
        set_error(error_out, "创建文件夹失败：%s", folder_name);
        return -1;
    }

    if (new_folder_id_out) {
        *new_folder_id_out = folder_id;
    }
    return 0;
}

int mtp_copy_object(int device_index, uint32_t object_id, uint32_t dest_storage_id, uint32_t dest_parent_id, char **error_out) {
    if (error_out) {
        *error_out = NULL;
    }
    LIBMTP_mtpdevice_t *device = NULL;
    if (open_device_by_index(device_index, &device, error_out) != 0) {
        return -1;
    }
    int ret = LIBMTP_Copy_Object(device, object_id, dest_storage_id, dest_parent_id);
    close_device(device);
    if (ret != 0) {
        set_error(error_out, "复制失败（id=%u）", object_id);
        return -1;
    }
    return 0;
}

int mtp_move_object(int device_index, uint32_t object_id, uint32_t dest_storage_id, uint32_t dest_parent_id, char **error_out) {
    if (error_out) {
        *error_out = NULL;
    }
    LIBMTP_mtpdevice_t *device = NULL;
    if (open_device_by_index(device_index, &device, error_out) != 0) {
        return -1;
    }
    int ret = LIBMTP_Move_Object(device, object_id, dest_storage_id, dest_parent_id);
    close_device(device);
    if (ret != 0) {
        set_error(error_out, "移动失败（id=%u）", object_id);
        return -1;
    }
    return 0;
}

int mtp_delete_object(int device_index, uint32_t object_id, char **error_out) {
    if (error_out) {
        *error_out = NULL;
    }

    LIBMTP_mtpdevice_t *device = NULL;
    if (open_device_by_index(device_index, &device, error_out) != 0) {
        return -1;
    }

    int ret = LIBMTP_Delete_Object(device, object_id);
    close_device(device);
    if (ret != 0) {
        set_error(error_out, "删除失败（id=%u）", object_id);
        return -1;
    }
    return 0;
}

int mtp_rename_object(int device_index, uint32_t object_id, const char *new_name, char **error_out) {
    if (error_out) {
        *error_out = NULL;
    }

    LIBMTP_mtpdevice_t *device = NULL;
    if (open_device_by_index(device_index, &device, error_out) != 0) {
        return -1;
    }

    LIBMTP_file_t *file = LIBMTP_Get_Filemetadata(device, object_id);
    if (!file) {
        close_device(device);
        set_error(error_out, "读取文件元数据失败（id=%u）", object_id);
        return -1;
    }

    int ret = LIBMTP_Set_File_Name(device, file, (char *)new_name);
    LIBMTP_destroy_file_t(file);
    close_device(device);

    if (ret != 0) {
        set_error(error_out, "重命名失败（id=%u）", object_id);
        return -1;
    }

    return 0;
}

void mtp_free_string(char *value) {
    free(value);
}
