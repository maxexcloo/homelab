# Studio's dataset takes the name of legacy Studio's, which was destroyed and refreshed out of state
# first; the provider renames it in place, keeping its data and snapshots.
moved {
  from = truenas_dataset.top_level["saturn/truenas-nvme/studio-next"]
  to   = truenas_dataset.top_level["saturn/truenas-nvme/studio"]
}
