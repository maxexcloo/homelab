output "talos_container_apps" {
  description = "TrueNAS app IDs of Talos container nodes, read by the clusters stack."
  value       = { for name, app in truenas_app.controlplane : name => app.id }
}
