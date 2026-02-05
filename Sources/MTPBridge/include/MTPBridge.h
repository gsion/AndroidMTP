#ifndef MTP_BRIDGE_H
#define MTP_BRIDGE_H

#include <stdint.h>

int mtp_list_devices(char **json_out, char **error_out);
int mtp_list_entries(int device_index, uint32_t storage_id, uint32_t parent_id, char **json_out, char **error_out);
int mtp_download_file(int device_index, uint32_t object_id, const char *local_path, char **error_out);
int mtp_upload_file(int device_index, uint32_t storage_id, uint32_t parent_id, const char *local_path, const char *remote_name, char **error_out);
int mtp_upload_file_with_id(int device_index, uint32_t storage_id, uint32_t parent_id, const char *local_path, const char *remote_name, uint32_t *new_object_id_out, char **error_out);
int mtp_create_folder(int device_index, uint32_t storage_id, uint32_t parent_id, const char *folder_name, uint32_t *new_folder_id_out, char **error_out);
int mtp_copy_object(int device_index, uint32_t object_id, uint32_t dest_storage_id, uint32_t dest_parent_id, char **error_out);
int mtp_move_object(int device_index, uint32_t object_id, uint32_t dest_storage_id, uint32_t dest_parent_id, char **error_out);
int mtp_delete_object(int device_index, uint32_t object_id, char **error_out);
int mtp_rename_object(int device_index, uint32_t object_id, const char *new_name, char **error_out);
int mtp_eject_device(int device_index, char **error_out);
void mtp_reset_session(void);
void mtp_upload_progress_begin(uint64_t total_bytes);
void mtp_upload_progress_set_uploaded(uint64_t uploaded_bytes);
void mtp_upload_progress_end(void);
int mtp_upload_progress_get(uint64_t *uploaded_out, uint64_t *total_out, int *active_out);
void mtp_upload_cancel_request(void);
int mtp_upload_cancel_requested(void);
void mtp_download_progress_begin(uint64_t total_bytes);
void mtp_download_progress_set_downloaded(uint64_t downloaded_bytes);
void mtp_download_progress_end(void);
int mtp_download_progress_get(uint64_t *downloaded_out, uint64_t *total_out, int *active_out);
void mtp_download_cancel_request(void);
int mtp_download_cancel_requested(void);
void mtp_free_string(char *value);

#endif
