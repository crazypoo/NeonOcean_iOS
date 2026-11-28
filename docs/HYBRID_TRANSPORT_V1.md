# Hybrid transport — read-only milestone

Optional encrypted BLE 0080/0081 ticket (71 bytes) pins an ephemeral TLS certificate and bearer. Device and scene reads prefer the LAN endpoint while BLE is connected; on failure retry safe reads over original BLE lane. No mutation, feeding or OTA uses LAN yet. UI shows last successful read route, not independent Wi-Fi connectivity. Local network permission denial falls back to BLE. Bonjour, RSSI/proximity, Wi-Fi-only, write transactions, live push and OTA uploads remain pending.
