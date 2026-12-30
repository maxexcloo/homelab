# Forget the clients of disabled interfaces, which unifi_client.host protects
# with prevent_destroy. Remove this file once applied.
moved {
  from = unifi_client.host["84:47:09:5a:6b:bc"]
  to   = unifi_client.disabled_mercury
}

moved {
  from = unifi_client.host["9c:6b:00:d7:e9:63"]
  to   = unifi_client.disabled_venus
}

moved {
  from = unifi_client.host["c8:ff:bf:0f:9f:d1"]
  to   = unifi_client.disabled_mars
}
