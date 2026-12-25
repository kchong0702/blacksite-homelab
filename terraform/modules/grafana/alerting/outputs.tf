output "folder_uid" {
  description = "UID of the Grafana folder that holds the alert rules."
  value       = grafana_folder.this.uid
}
